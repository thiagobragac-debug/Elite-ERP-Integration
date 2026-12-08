-- Carência de adubação configurável (antes: 30 dias fixos no servidor).
-- Lê configuracoes.pecuaria.carenciaAdubacaoDias da PRIMEIRA fazenda do tenant (a mesma que a
-- tela Configurações > Bovinocultura grava e useParametrosPecuaria lê). Faixa 0–180; fora dela ou
-- ausente, vale 30 (o comportamento anterior). O front espelha em carenciaDoPasto().

CREATE OR REPLACE FUNCTION public.fn_carencia_adubacao_dias(p_tenant_id uuid)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(
    (SELECT CASE
              WHEN (f.configuracoes->'pecuaria'->>'carenciaAdubacaoDias') ~ '^[0-9]+([.][0-9]+)?$'
               AND (f.configuracoes->'pecuaria'->>'carenciaAdubacaoDias')::numeric BETWEEN 0 AND 180
              THEN round((f.configuracoes->'pecuaria'->>'carenciaAdubacaoDias')::numeric)::int
            END
       FROM public.fazendas f
      WHERE f.tenant_id = p_tenant_id
      ORDER BY f.created_at ASC, f.id ASC
      LIMIT 1),
    30);
$function$;

-- A assinatura antiga (2 args) sairia ambígua ao lado da nova com DEFAULT; só o gatilho a usa.
DROP FUNCTION IF EXISTS public.pasto_carencia_fim(date, date);

CREATE OR REPLACE FUNCTION public.pasto_carencia_fim(
  p_fertilizacao date, p_carencia_ate date, p_dias_adubacao integer DEFAULT 30)
 RETURNS date
 LANGUAGE sql
 IMMUTABLE
AS $function$
  SELECT CASE
    WHEN p_fertilizacao IS NULL AND p_carencia_ate IS NULL THEN NULL
    ELSE GREATEST(
      COALESCE(p_fertilizacao + COALESCE(p_dias_adubacao, 30), DATE '0001-01-01'),
      COALESCE(p_carencia_ate,      DATE '0001-01-01')
    )
  END;
$function$;

CREATE OR REPLACE FUNCTION public.trg_valida_pasto_animal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_pasto RECORD;
  v_fim   date;
  v_hoje  date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
  IF NEW.pasto_id IS NULL THEN
    RETURN NEW;
  END IF;
  IF TG_OP = 'UPDATE' AND NEW.pasto_id IS NOT DISTINCT FROM OLD.pasto_id THEN
    RETURN NEW;
  END IF;

  -- Nascimento na fazenda: a cria herda o pasto da mãe, que já está lá. Barrar o parto por
  -- carência/reforma do pasto da própria mãe só impediria o cadastro da cria.
  IF TG_OP = 'INSERT'
     AND NEW.mae_brinco IS NOT NULL
     AND EXISTS (
         SELECT 1 FROM public.animais m
          WHERE m.tenant_id = NEW.tenant_id
            AND m.brinco = NEW.mae_brinco
            AND m.deleted_at IS NULL
            AND m.pasto_id = NEW.pasto_id
     ) THEN
    RETURN NEW;
  END IF;

  SELECT tenant_id, status, deleted_at, data_ultima_fertilizacao, carencia_ate
    INTO v_pasto
    FROM public.pastos
   WHERE id = NEW.pasto_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pasto informado não existe.';
  END IF;
  IF v_pasto.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
    RAISE EXCEPTION 'Acesso Negado: pasto não pertence ao mesmo tenant do animal.';
  END IF;
  IF v_pasto.deleted_at IS NOT NULL THEN
    RAISE EXCEPTION 'Ação bloqueada: o pasto foi excluído e não aceita animais.';
  END IF;
  IF v_pasto.status = 'em_reforma' THEN
    RAISE EXCEPTION 'Ação bloqueada: pasto está em processo de Reforma e não aceita novos animais.';
  END IF;

  v_fim := public.pasto_carencia_fim(
    v_pasto.data_ultima_fertilizacao,
    v_pasto.carencia_ate,
    public.fn_carencia_adubacao_dias(v_pasto.tenant_id)
  );
  IF v_fim IS NOT NULL AND v_fim > v_hoje THEN
    RAISE EXCEPTION 'Ação bloqueada: pasto em carência química até % (faltam % dia(s)).',
      to_char(v_fim, 'DD/MM/YYYY'), (v_fim - v_hoje);
  END IF;

  RETURN NEW;
END;
$function$;
