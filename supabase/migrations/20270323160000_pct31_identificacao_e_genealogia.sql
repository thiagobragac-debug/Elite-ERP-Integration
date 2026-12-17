-- PCT-31 / REB-24 e REB-25
-- REB-24: genealogia vinculada validada no servidor (mãe fêmea, pai macho, ninguém é pai/mãe de si mesmo,
-- mãe nascida pelo menos 12 meses antes da cria) e a cria do parto passa a gravar mae_id
-- (reproducao_criar_cria, definição VIVA de 15/12/2026).
-- REB-25: número oficial (SISBOV/PNIB) com 15 dígitos; troca de chip de animal que já tinha chip só pela
-- RPC trocar_brinco_eletronico, que exige o motivo e grava em audit_logs.
CREATE OR REPLACE FUNCTION public.trg_animais_identificacao_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
  v_m record;
  v_p record;
  v_dig text;
BEGIN
  IF NEW.mae_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.mae_id IS DISTINCT FROM OLD.mae_id
        OR NEW.data_nascimento IS DISTINCT FROM OLD.data_nascimento) THEN
    SELECT id, sexo, data_nascimento, brinco, tenant_id INTO v_m FROM public.animais WHERE id = NEW.mae_id;
    IF NOT FOUND OR v_m.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'A mãe informada não existe neste cliente.' USING ERRCODE = 'P0001';
    END IF;
    IF upper(coalesce(v_m.sexo, '')) <> 'F' THEN
      RAISE EXCEPTION 'A mãe (%) precisa ser fêmea.', v_m.brinco USING ERRCODE = 'P0001';
    END IF;
    IF v_m.data_nascimento IS NOT NULL AND NEW.data_nascimento IS NOT NULL
       AND v_m.data_nascimento > NEW.data_nascimento - 365 THEN
      RAISE EXCEPTION 'A mãe (%) precisa ter nascido pelo menos 12 meses antes da cria.', v_m.brinco USING ERRCODE = 'P0001';
    END IF;
  END IF;
  IF NEW.pai_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.pai_id IS DISTINCT FROM OLD.pai_id) THEN
    SELECT id, sexo, brinco, tenant_id INTO v_p FROM public.animais WHERE id = NEW.pai_id;
    IF NOT FOUND OR v_p.tenant_id IS DISTINCT FROM NEW.tenant_id THEN
      RAISE EXCEPTION 'O pai informado não existe neste cliente.' USING ERRCODE = 'P0001';
    END IF;
    IF upper(coalesce(v_p.sexo, '')) <> 'M' THEN
      RAISE EXCEPTION 'O pai (%) precisa ser macho.', v_p.brinco USING ERRCODE = 'P0001';
    END IF;
  END IF;

  IF NULLIF(btrim(coalesce(NEW.id_oficial, '')), '') IS NOT NULL
     AND (TG_OP = 'INSERT' OR NEW.id_oficial IS DISTINCT FROM OLD.id_oficial) THEN
    v_dig := btrim(NEW.id_oficial);
    IF NEW.id_oficial_tipo IN ('SISBOV', 'PNIB') AND v_dig !~ '^[0-9]{15}$' THEN
      RAISE EXCEPTION 'O número oficial % deve ter 15 dígitos (somente números).', NEW.id_oficial_tipo USING ERRCODE = 'P0001';
    END IF;
    NEW.id_oficial := v_dig;
    IF NEW.id_oficial_tipo IS NULL THEN
      NEW.id_oficial_tipo := 'SISBOV';
    END IF;
  END IF;

  -- Chip que já existia não muda por edição comum: perda/defeito têm motivo (RPC trocar_brinco_eletronico)
  IF TG_OP = 'UPDATE' AND auth.uid() IS NOT NULL
     AND length(regexp_replace(coalesce(OLD.brinco_eletronico, ''), '\D', '', 'g')) >= 15
     AND regexp_replace(coalesce(NEW.brinco_eletronico, ''), '\D', '', 'g')
         IS DISTINCT FROM regexp_replace(coalesce(OLD.brinco_eletronico, ''), '\D', '', 'g')
     AND coalesce(current_setting('tauze.troca_chip', true), '') <> 'on' THEN
    RAISE EXCEPTION 'O animal já tem brinco eletrônico. Para trocar ou retirar o chip use "Trocar brinco eletrônico" e informe o motivo (perda, defeito).'
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_animais_identificacao_valida() FROM PUBLIC, anon;
DROP TRIGGER IF EXISTS trg_animais_identificacao_valida ON public.animais;
CREATE TRIGGER trg_animais_identificacao_valida
  BEFORE INSERT OR UPDATE ON public.animais
  FOR EACH ROW EXECUTE FUNCTION public.trg_animais_identificacao_valida();

CREATE OR REPLACE FUNCTION public.trocar_brinco_eletronico(p_animal_id uuid, p_novo text, p_motivo text, p_tenant_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  a      public.animais%ROWTYPE;
  v_novo text := NULLIF(regexp_replace(coalesce(p_novo, ''), '\D', '', 'g'), '');
BEGIN
  IF NOT public.fn_tenant_autorizado(p_tenant_id) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Acesso negado.');
  END IF;
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
    RETURN jsonb_build_object('success', false, 'error', 'Seu perfil não tem permissão para alterar o cadastro de animais.');
  END IF;
  IF btrim(coalesce(p_motivo, '')) = '' THEN
    RETURN jsonb_build_object('success', false, 'error', 'Informe o motivo da troca (perda, defeito...).');
  END IF;
  IF v_novo IS NOT NULL AND length(v_novo) <> 15 THEN
    RETURN jsonb_build_object('success', false, 'error', 'O brinco eletrônico (chip) deve ter 15 dígitos.');
  END IF;
  SELECT * INTO a FROM public.animais WHERE id = p_animal_id AND tenant_id = p_tenant_id AND deleted_at IS NULL FOR UPDATE;
  IF NOT FOUND THEN
    RETURN jsonb_build_object('success', false, 'error', 'Animal não encontrado.');
  END IF;
  IF v_novo IS NOT NULL AND EXISTS (
       SELECT 1 FROM public.animais x
        WHERE x.tenant_id = p_tenant_id AND x.deleted_at IS NULL AND x.id <> a.id
          AND regexp_replace(coalesce(x.brinco_eletronico, ''), '\D', '', 'g') = v_novo) THEN
    RETURN jsonb_build_object('success', false, 'error', 'Já existe outro animal com este brinco eletrônico.');
  END IF;

  PERFORM set_config('tauze.troca_chip', 'on', true);
  UPDATE public.animais SET brinco_eletronico = v_novo, updated_at = now() WHERE id = a.id;
  PERFORM set_config('tauze.troca_chip', 'off', true);

  INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, entity_id, description, old_data, new_data, table_name, record_id)
  VALUES (p_tenant_id, auth.uid(), 'TROCA_BRINCO_ELETRONICO', 'animais', a.id,
          'Troca de chip do animal ' || a.brinco || ': ' || btrim(p_motivo),
          jsonb_build_object('brinco_eletronico', a.brinco_eletronico),
          jsonb_build_object('brinco_eletronico', v_novo, 'motivo', btrim(p_motivo)), 'animais', a.id);
  RETURN jsonb_build_object('success', true);
END;
$function$;
REVOKE ALL ON FUNCTION public.trocar_brinco_eletronico(uuid, text, text, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.trocar_brinco_eletronico(uuid, text, text, uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.reproducao_criar_cria(p_evento_id uuid, p_tenant_id uuid, p_cria jsonb, p_touro text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ev       RECORD;
    v_mae      RECORD;
    v_pai      RECORD;
    v_lot      RECORD;
    v_brinco   text := NULLIF(btrim(COALESCE(p_cria->>'brinco', '')), '');
    v_sexo     text := CASE WHEN p_cria->>'sexo' ILIKE 'F%' THEN 'F' ELSE 'M' END;
    v_peso     numeric := NULLIF(p_cria->>'peso_nascimento', '')::numeric;
    v_prov     boolean := false;
    v_base     text;
    v_i        int := 1;
    v_lote     uuid;
    v_ocupacao int;
    v_aviso    text;
    v_raca     text;
    v_comp     text;
    v_confirma boolean := false;
    v_id       uuid;
BEGIN
    SELECT id, animal_id, data_evento, resultado INTO v_ev
      FROM eventos_reprodutivos WHERE id = p_evento_id AND tenant_id = p_tenant_id;
    SELECT id, brinco, raca, fazenda_id, lote_id, pasto_id, especie_id, aptidao_id, finalidade INTO v_mae
      FROM animais WHERE id = v_ev.animal_id AND tenant_id = p_tenant_id;
    IF v_mae.id IS NULL THEN
        RAISE EXCEPTION 'Matriz não encontrada para cadastrar a cria.';
    END IF;

    IF v_brinco IS NULL THEN
        -- Provisório: BZ-<mãe>-<ano>; a segunda cria do ano (gemelar) ganha -2.
        v_prov := true;
        v_base := 'BZ-' || v_mae.brinco || '-' || to_char(v_ev.data_evento, 'YY');
        v_brinco := v_base;
        WHILE public.fn_brinco_ocupado(p_tenant_id, v_mae.fazenda_id, v_brinco) LOOP
            v_i := v_i + 1;
            v_brinco := v_base || '-' || v_i;
        END LOOP;
    ELSIF public.fn_brinco_ocupado(p_tenant_id, v_mae.fazenda_id, v_brinco) THEN
        RAISE EXCEPTION 'O brinco % já está em uso por outro animal. Informe outro brinco para a cria.', v_brinco;
    END IF;

    SELECT * INTO v_pai FROM public.fn_pai_da_gestacao(p_tenant_id, v_mae.id, v_ev.data_evento, p_touro);
    v_raca := v_mae.raca;
    IF NULLIF(btrim(COALESCE(v_pai.raca, '')), '') IS NOT NULL THEN
        IF NULLIF(btrim(COALESCE(v_mae.raca, '')), '') IS NULL THEN
            v_raca := v_pai.raca; v_confirma := true;
        ELSIF lower(btrim(v_pai.raca)) <> lower(btrim(v_mae.raca)) THEN
            v_raca := 'Cruzado (corte)';
            v_comp := '½ ' || btrim(v_pai.raca) || ' × ½ ' || btrim(v_mae.raca);
        END IF;
    ELSIF v_pai.touro IS NOT NULL THEN
        -- Pai só com nome (sêmen) ou touro sem raça no cadastro: fica a da mãe até confirmarem.
        v_confirma := true;
    END IF;

    -- Lote da mãe: herda só se existir, aceitar o sexo da cria e tiver vaga (aviso, não bloqueio).
    v_lote := v_mae.lote_id;
    IF v_lote IS NOT NULL THEN
        SELECT capacidade, sexo_permitido, deleted_at, nome INTO v_lot
          FROM lotes WHERE id = v_lote AND tenant_id = p_tenant_id;
        IF NOT FOUND OR v_lot.deleted_at IS NOT NULL THEN
            v_lote := NULL; v_aviso := 'lote da mãe não existe mais';
        ELSIF COALESCE(upper(v_lot.sexo_permitido), 'MISTO') NOT IN ('MISTO', '')
              AND left(upper(v_lot.sexo_permitido), 1) <> v_sexo THEN
            v_lote := NULL; v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" não aceita este sexo';
        ELSIF COALESCE(v_lot.capacidade, 0) > 0 THEN
            SELECT count(*) INTO v_ocupacao FROM animais
             WHERE lote_id = v_lote AND tenant_id = p_tenant_id AND deleted_at IS NULL
               AND upper(status) IN ('ATIVO', 'QUARENTENA');
            IF v_ocupacao >= v_lot.capacidade THEN
                v_lote := NULL;
                v_aviso := 'o lote "' || COALESCE(v_lot.nome, '?') || '" está lotado (' || v_ocupacao || '/' || v_lot.capacidade || ')';
            END IF;
        END IF;
    END IF;

    INSERT INTO animais (
        tenant_id, fazenda_id, brinco, sexo, raca, categoria, status, data_nascimento,
        peso_inicial, peso_atual, lote_id, pasto_id, especie_id, aptidao_id, finalidade,
        origem, mae_brinco, pai_brinco, tipo_parto, tipo_concepcao,
        parto_evento_id, brinco_provisorio, composicao_racial, raca_a_confirmar, mae_id
    ) VALUES (
        p_tenant_id, v_mae.fazenda_id, v_brinco, v_sexo, v_raca,
        CASE WHEN v_sexo = 'F' THEN 'Bezerra' ELSE 'Bezerro' END, 'ATIVO', v_ev.data_evento,
        v_peso, v_peso, v_lote, v_mae.pasto_id, v_mae.especie_id, v_mae.aptidao_id, v_mae.finalidade,
        'Nascimento na fazenda', v_mae.brinco, v_pai.touro, v_ev.resultado, v_pai.tipo_concepcao,
        p_evento_id, v_prov, v_comp, v_confirma, v_mae.id
    ) RETURNING id INTO v_id;

    -- Peso ao nascer é a primeira pesagem: sem ela o GMD da cria começa sem ponto inicial.
    IF v_peso >= 5 THEN
        INSERT INTO pesagens (tenant_id, fazenda_id, animal_id, peso, data_pesagem, observacao)
        VALUES (p_tenant_id, v_mae.fazenda_id, v_id, v_peso, v_ev.data_evento, 'Peso ao nascer');
    END IF;

    IF v_aviso IS NOT NULL THEN
        UPDATE eventos_reprodutivos
           SET observacoes = btrim(COALESCE(observacoes, '') || ' [Aviso: cria ' || v_brinco || ' cadastrada sem lote — ' || v_aviso || '.]')
         WHERE id = p_evento_id;
    END IF;
    RETURN v_brinco;
END;
$function$;

