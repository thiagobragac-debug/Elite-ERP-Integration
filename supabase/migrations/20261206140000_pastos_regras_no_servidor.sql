-- ============================================================================
-- Pastos: regras de negócio que só existiam no navegador passam a valer no servidor
--
--  1. pastos.carencia_ate (date)  — fim da carência de produto (herbicida/defensivo),
--     informada no Manejo conforme a bula. Soma-se à carência de adubação (+30 dias).
--  2. Trigger de animais: entrada de animal em pasto bloqueada quando o pasto está
--     excluído, em reforma OU em carência (adubação ou produto) — vale para cadastro de
--     animal, Associar, Remanejar, importação, RPCs.
--  3. Trigger de pastos: não entra em reforma nem é excluído com animais ativos dentro.
--  4. Nome único por fazenda entre pastos ativos (sem diferenciar maiúsculas/espaços).
--  5. Coordenadas: formato "lat, long" dentro dos limites (aplica a gravações novas).
--
-- A carência de adubação (30 dias) espelha CARENCIA_QUIMICA_DIAS do front
-- (src/constants/livestock.ts). Se um mudar, mude o outro.
-- ============================================================================

-- 1. Carência de produto ------------------------------------------------------
ALTER TABLE public.pastos ADD COLUMN IF NOT EXISTS carencia_ate date;
COMMENT ON COLUMN public.pastos.carencia_ate IS
  'Fim da carência de produto químico (herbicida/defensivo) conforme bula; animais não entram até esta data.';

-- Fim efetivo da carência = o que termina por último entre adubação+30d e carencia_ate.
CREATE OR REPLACE FUNCTION public.pasto_carencia_fim(p_fertilizacao date, p_carencia_ate date)
RETURNS date
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN p_fertilizacao IS NULL AND p_carencia_ate IS NULL THEN NULL
    ELSE GREATEST(
      COALESCE(p_fertilizacao + 30, DATE '0001-01-01'),
      COALESCE(p_carencia_ate,      DATE '0001-01-01')
    )
  END;
$$;

-- 2. Entrada de animal em pasto ----------------------------------------------
CREATE OR REPLACE FUNCTION public.trg_valida_pasto_animal()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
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

  v_fim := public.pasto_carencia_fim(v_pasto.data_ultima_fertilizacao, v_pasto.carencia_ate);
  IF v_fim IS NOT NULL AND v_fim > v_hoje THEN
    RAISE EXCEPTION 'Ação bloqueada: pasto em carência química até % (faltam % dia(s)).',
      to_char(v_fim, 'DD/MM/YYYY'), (v_fim - v_hoje);
  END IF;

  RETURN NEW;
END;
$$;
-- (o trigger trg_valida_pasto_animal já existe em animais: BEFORE INSERT OR UPDATE OF pasto_id)

-- 3. Pasto com animais não entra em reforma nem é excluído ---------------------
CREATE OR REPLACE FUNCTION public.trg_valida_pasto_com_animais()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $$
DECLARE
  v_qtd integer;
BEGIN
  IF (NEW.status = 'em_reforma' AND NEW.status IS DISTINCT FROM OLD.status)
     OR (NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL) THEN
    SELECT count(*) INTO v_qtd
      FROM public.animais a
     WHERE a.pasto_id = NEW.id
       AND a.deleted_at IS NULL
       AND upper(a.status) = 'ATIVO';
    IF v_qtd > 0 THEN
      IF NEW.deleted_at IS NOT NULL AND OLD.deleted_at IS NULL THEN
        RAISE EXCEPTION 'Ação bloqueada: o pasto tem % animal(is) alocado(s). Remaneje-os antes de excluir.', v_qtd;
      END IF;
      RAISE EXCEPTION 'Ação bloqueada: o pasto tem % animal(is) alocado(s). Remaneje-os antes de iniciar a reforma.', v_qtd;
    END IF;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_valida_pasto_com_animais ON public.pastos;
CREATE TRIGGER trg_valida_pasto_com_animais
  BEFORE UPDATE OF status, deleted_at ON public.pastos
  FOR EACH ROW EXECUTE FUNCTION public.trg_valida_pasto_com_animais();

-- 4. Nome único por fazenda (somente pastos ativos) ----------------------------
CREATE UNIQUE INDEX IF NOT EXISTS uq_pastos_nome_fazenda_ativo
  ON public.pastos (
    tenant_id,
    COALESCE(fazenda_id, '00000000-0000-0000-0000-000000000000'::uuid),
    lower(btrim(nome))
  )
  WHERE deleted_at IS NULL;

-- 5. Coordenadas "lat, long" dentro dos limites --------------------------------
CREATE OR REPLACE FUNCTION public.coordenadas_validas(p_coord text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
    WHEN p_coord IS NULL OR btrim(p_coord) = '' THEN true
    WHEN btrim(p_coord) !~ '^-?\d{1,3}(\.\d+)?,\s*-?\d{1,3}(\.\d+)?$' THEN false
    ELSE abs(split_part(btrim(p_coord), ',', 1)::numeric) <= 90
     AND abs(btrim(split_part(btrim(p_coord), ',', 2))::numeric) <= 180
  END;
$$;

-- NOT VALID: não reprova linhas antigas, só valida inserts/updates daqui para frente.
ALTER TABLE public.pastos DROP CONSTRAINT IF EXISTS pastos_coordenadas_validas_chk;
ALTER TABLE public.pastos
  ADD CONSTRAINT pastos_coordenadas_validas_chk
  CHECK (public.coordenadas_validas(coordenadas)) NOT VALID;

NOTIFY pgrst, 'reload schema';
