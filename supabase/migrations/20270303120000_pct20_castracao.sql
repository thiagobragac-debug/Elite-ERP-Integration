-- PCT-20 / REB-10 — castração: data, método e registro na linha do tempo.
--
-- Antes: animais.castrado existia (a regra de categoria e a view leem) mas nenhuma tela o gravava.
-- Agora: animais.data_castracao + animais.castracao_metodo e a RPC rpc_registrar_castracao (em lote):
--   * permissão bovinocultura_animais/write; só macho ATIVO ou QUARENTENA e ainda inteiro;
--   * grava castrado = true, data_castracao e método;
--   * insere um manejo em `sanidade` (tipo CIRURGIA, título "Castração", REALIZADO, sem produto), para o
--     evento aparecer na linha do tempo do animal. O gatilho de permissão da Sanidade é liberado pelo sinal
--     local tauze.origem_reproducao só depois de a RPC conferir a permissão dela (mesmo mecanismo do PCT-04).
-- Fêmea, animal já castrado e animal fora do rebanho são ignorados e voltam na contagem de "ignorados".

ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS data_castracao date;
ALTER TABLE public.animais ADD COLUMN IF NOT EXISTS castracao_metodo text;

ALTER TABLE public.animais DROP CONSTRAINT IF EXISTS animais_castracao_metodo_check;
ALTER TABLE public.animais
  ADD CONSTRAINT animais_castracao_metodo_check
  CHECK (castracao_metodo IS NULL OR castracao_metodo IN ('CIRURGICA', 'BURDIZZO', 'ELASTRADOR', 'IMUNOCASTRACAO'));

CREATE OR REPLACE FUNCTION public.rpc_registrar_castracao(
  p_tenant_id   uuid,
  p_animal_ids  uuid[],
  p_data        date,
  p_metodo      text DEFAULT 'CIRURGICA',
  p_observacao  text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_hoje    date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_metodo  text := upper(btrim(coalesce(p_metodo, 'CIRURGICA')));
  v_obs     text := nullif(btrim(coalesce(p_observacao, '')), '');
  v_pedidos int;
  v_ids     uuid[];
  v_feitos  int := 0;
BEGIN
  IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_animais', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar castração.' USING ERRCODE = '42501';
  END IF;
  IF p_tenant_id IS NULL
     OR (auth.uid() IS NOT NULL AND NOT auth_helpers.pode_acessar_tenant(p_tenant_id)) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.' USING ERRCODE = '42501';
  END IF;
  IF p_animal_ids IS NULL OR coalesce(array_length(p_animal_ids, 1), 0) = 0 THEN
    RAISE EXCEPTION 'Selecione ao menos um animal.' USING ERRCODE = 'P0001';
  END IF;
  IF array_length(p_animal_ids, 1) > 2000 THEN
    RAISE EXCEPTION 'Castração limitada a 2000 animais por operação.' USING ERRCODE = 'P0001';
  END IF;
  IF p_data IS NULL OR p_data > v_hoje THEN
    RAISE EXCEPTION 'Informe a data da castração (hoje ou anterior).' USING ERRCODE = 'P0001';
  END IF;
  IF v_metodo NOT IN ('CIRURGICA', 'BURDIZZO', 'ELASTRADOR', 'IMUNOCASTRACAO') THEN
    RAISE EXCEPTION 'Método inválido (use CIRURGICA, BURDIZZO, ELASTRADOR ou IMUNOCASTRACAO).' USING ERRCODE = 'P0001';
  END IF;

  -- A sanidade é gravada pela RPC já com a permissão de animais conferida (ver PCT-04/SAN-03).
  PERFORM set_config('tauze.origem_reproducao', '1', true);

  v_pedidos := (SELECT count(DISTINCT x) FROM unnest(p_animal_ids) x);

  -- Só macho inteiro que está no rebanho, com a data depois do nascimento (a castração pode ser anterior à entrada: animal comprado já castrado)
  SELECT coalesce(array_agg(a.id), '{}') INTO v_ids
    FROM public.animais a
   WHERE a.id = ANY (p_animal_ids)
     AND a.tenant_id = p_tenant_id
     AND a.deleted_at IS NULL
     AND upper(coalesce(a.sexo, '')) = 'M'
     AND coalesce(a.castrado, false) = false
     AND upper(coalesce(a.status, '')) IN ('ATIVO', 'QUARENTENA')
     AND (a.data_nascimento IS NULL OR p_data >= a.data_nascimento);

  IF coalesce(array_length(v_ids, 1), 0) > 0 THEN
    UPDATE public.animais a
       SET castrado        = true,
           data_castracao  = p_data,
           castracao_metodo = v_metodo
     WHERE a.id = ANY (v_ids) AND a.tenant_id = p_tenant_id;
    GET DIAGNOSTICS v_feitos = ROW_COUNT;

    INSERT INTO public.sanidade
        (tenant_id, fazenda_id, animal_id, lote_id, tipo, titulo, data_manejo, status, observacao, origem)
    SELECT a.tenant_id, a.fazenda_id, a.id, a.lote_id, 'CIRURGIA', 'Castração', p_data, 'REALIZADO',
           'Método: ' || CASE v_metodo
                           WHEN 'CIRURGICA' THEN 'cirúrgica'
                           WHEN 'BURDIZZO' THEN 'burdizzo'
                           WHEN 'ELASTRADOR' THEN 'elastrador'
                           ELSE 'imunocastração' END || coalesce('. ' || v_obs, ''),
           'MANUAL'
      FROM public.animais a
     WHERE a.id = ANY (v_ids) AND a.tenant_id = p_tenant_id;

    INSERT INTO public.audit_logs (tenant_id, user_id, action, entity, description, new_data, created_at)
    VALUES (p_tenant_id, auth.uid(), 'CASTRACAO', 'animais',
            'Castração (' || v_metodo || ') de ' || v_feitos || ' animal(is) em ' || to_char(p_data, 'DD/MM/YYYY'),
            jsonb_build_object('metodo', v_metodo, 'data', p_data, 'observacao', v_obs, 'animais', to_jsonb(v_ids)),
            now());
  END IF;

  RETURN jsonb_build_object('castrados', v_feitos, 'ignorados', v_pedidos - v_feitos);
END
$fn$;

REVOKE ALL ON FUNCTION public.rpc_registrar_castracao(uuid, uuid[], date, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_registrar_castracao(uuid, uuid[], date, text, text) TO authenticated;
