-- PCT-13 · ROM-02 e ROM-03 — Transferência não vira "Abate"; lista de embarque completa e com a carência do servidor.
-- Depende de 20270104100000 (fn_brincos_em_uso_na_fazenda).
--
-- ROM-02: conclude_romaneio grava baixa_tipo TRANSFERENCIA quando o gado vai para propriedade de terceiro; a fazenda de
-- destino passa a ser gravada dentro de process_romaneio_embarque (antes um segundo UPDATE do navegador, que podia falhar).
-- Como o brinco é único por fazenda (REB-06), embarque e chegada avisam quando o número já existe no destino.
-- ROM-03: get_animais_embarque devolve uma linha enxuta por animal (última pesagem e carência de abate prontas), paginável.
-- Idempotente. Aplicar com: npx supabase db query --linked -f <este arquivo>

-- Troca um trecho da definição VIVA da função (não do arquivo do repositório): falha se o trecho não aparecer o
-- número esperado de vezes e não faz nada se a marca já estiver lá (pode rodar de novo).
CREATE OR REPLACE FUNCTION pg_temp.pct13_troca(p_fn regprocedure, p_de text, p_para text, p_vezes int, p_marca text)
RETURNS void LANGUAGE plpgsql AS $h$
DECLARE v_def text := pg_get_functiondef(p_fn); v_n int;
BEGIN
  IF position(p_marca IN v_def) > 0 THEN RETURN; END IF;
  v_n := (length(v_def) - length(replace(v_def, p_de, ''))) / length(p_de);
  IF v_n <> p_vezes THEN
    RAISE EXCEPTION 'PCT-13: trecho encontrado % vez(es) em % (esperado %): %', v_n, p_fn, p_vezes, p_de;
  END IF;
  EXECUTE replace(v_def, p_de, p_para);
END $h$;

SELECT pg_temp.pct13_troca('public.conclude_romaneio(uuid,text,uuid,jsonb)'::regprocedure,
  '    v_obs         text;', '    v_obs         text;
    v_brincos     text;   -- PCT-13', 1, 'v_brincos     text;');
SELECT pg_temp.pct13_troca('public.conclude_romaneio(uuid,text,uuid,jsonb)'::regprocedure,
  'baixa_tipo = CASE v_destino WHEN ''VENDA'' THEN ''VENDA'' ELSE ''ABATE'' END',
  'baixa_tipo = CASE v_destino WHEN ''VENDA'' THEN ''VENDA'' WHEN ''ABATE'' THEN ''ABATE'' ELSE ''TRANSFERENCIA'' END', 1,
  'ELSE ''TRANSFERENCIA'' END');
SELECT pg_temp.pct13_troca('public.conclude_romaneio(uuid,text,uuid,jsonb)'::regprocedure,
  'baixa_motivo = CASE v_destino WHEN ''VENDA'' THEN ''Venda'' ELSE ''Abate'' END',
  'baixa_motivo = CASE v_destino WHEN ''VENDA'' THEN ''Venda'' WHEN ''ABATE'' THEN ''Abate'' ELSE ''Transferência'' END', 1,
  'ELSE ''Transferência'' END');
SELECT pg_temp.pct13_troca('public.conclude_romaneio(uuid,text,uuid,jsonb)'::regprocedure,
  '        novo_status := ''ATIVO'';',
  '        v_brincos := public.fn_brincos_em_uso_na_fazenda(v_auth_tenant,
            ARRAY(SELECT a.id FROM animais a WHERE a.romaneio_id = p_id AND a.tenant_id = v_auth_tenant
                   AND a.status = ''EM_TRANSITO'' AND a.id <> ALL (v_mortos)), v_rom.fazenda_destino_id);
        IF v_brincos IS NOT NULL THEN
            RAISE EXCEPTION ''Já existe animal com o mesmo brinco na fazenda de destino: %. Edite o brinco em Animais antes de confirmar a chegada.'', left(v_brincos, 300);
        END IF;
        novo_status := ''ATIVO'';', 1, 'fn_brincos_em_uso_na_fazenda');

SELECT pg_temp.pct13_troca('public.process_romaneio_embarque(jsonb,uuid,uuid)'::regprocedure,
  '    v_just          TEXT;', '    v_just          TEXT;
    v_faz_destino   UUID;  -- PCT-13
    v_brincos       TEXT;  -- PCT-13', 1, 'v_faz_destino   UUID;');
SELECT pg_temp.pct13_troca('public.process_romaneio_embarque(jsonb,uuid,uuid)'::regprocedure,
  'especie_id, aptidao_id, tipo_destino', 'especie_id, aptidao_id, fazenda_destino_id, tipo_destino', 1,
  'fazenda_destino_id, tipo_destino');
SELECT pg_temp.pct13_troca('public.process_romaneio_embarque(jsonb,uuid,uuid)'::regprocedure,
  'p_payload->>''aptidao_id'',', 'p_payload->>''aptidao_id'',
        v_faz_destino,', 1, 'v_faz_destino,');
SELECT pg_temp.pct13_troca('public.process_romaneio_embarque(jsonb,uuid,uuid)'::regprocedure,
  '    -- codigo fica por conta do default da coluna',
  '    -- PCT-13 (ROM-02): fazenda do grupo que recebe; sem ela, a transferência é para propriedade de terceiro.
    IF v_tipo_destino = ''TRANSFERENCIA'' THEN
        v_faz_destino := nullif(p_payload->''formData''->>''fazenda_destino_id'', '''')::UUID;
        IF v_faz_destino = p_fazenda_id THEN
            RAISE EXCEPTION ''A fazenda de destino é a mesma de origem.'';
        END IF;
        IF v_faz_destino IS NOT NULL THEN
            IF NOT EXISTS (SELECT 1 FROM fazendas WHERE id = v_faz_destino AND tenant_id = v_auth_tenant) THEN
                RAISE EXCEPTION ''Fazenda de destino não encontrada neste tenant.'';
            END IF;
            v_brincos := public.fn_brincos_em_uso_na_fazenda(v_auth_tenant, v_ids, v_faz_destino);
            IF v_brincos IS NOT NULL THEN
                RAISE EXCEPTION ''Já existe animal com o mesmo brinco na fazenda de destino: %. Troque o brinco antes de transferir.'', left(v_brincos, 300);
            END IF;
        END IF;
    END IF;

    -- codigo fica por conta do default da coluna', 1, 'PCT-13 (ROM-02)');

-- Registros antigos gravados como abate por engano.
UPDATE public.animais
   SET baixa_tipo = 'TRANSFERENCIA', baixa_motivo = replace(baixa_motivo, 'Abate —', 'Transferência —')
 WHERE status = 'TRANSFERIDO' AND baixa_tipo = 'ABATE';

CREATE OR REPLACE FUNCTION public.get_animais_embarque(p_tenant_id uuid, p_fazenda_id uuid)
 RETURNS TABLE(id uuid, brinco text, raca text, sexo text, categoria text, status text, lote_id uuid, lote_nome text,
               peso_atual numeric, data_ultima_pesagem date, em_carencia boolean, liberacao date)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
BEGIN
  PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
  IF NOT auth_helpers.pode_acessar_tenant(p_tenant_id) THEN
    RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão.' USING ERRCODE = '42501';
  END IF;
  IF NOT (public.fn_pode_modulo('bovinocultura_romaneios', 'read') OR public.fn_pode_modulo('bovinocultura_animais', 'read')) THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para ver os animais do embarque.' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  WITH car AS (
    SELECT c.animal_id, max(c.liberacao) AS liberacao
      FROM public.fn_animais_em_carencia_abate(p_tenant_id, (now() AT TIME ZONE 'America/Sao_Paulo')::date) c
     GROUP BY c.animal_id)
  SELECT a.id, a.brinco, a.raca, a.sexo::text, a.categoria::text, a.status, a.lote_id, l.nome::text,
         -- última pesagem; sem pesagem, o peso do cadastro; sem nenhum, 0 (o embarque pede para pesar)
         COALESCE(p.peso, NULLIF(a.peso_atual, 0), a.peso_inicial, 0)::numeric,
         p.data_pesagem, c.animal_id IS NOT NULL, c.liberacao
    FROM public.animais a
    LEFT JOIN public.lotes l ON l.id = a.lote_id
    LEFT JOIN car c ON c.animal_id = a.id
    LEFT JOIN LATERAL (
      SELECT pe.peso, pe.data_pesagem FROM public.pesagens pe
       WHERE pe.tenant_id = a.tenant_id AND pe.animal_id = a.id AND pe.deleted_at IS NULL
       ORDER BY pe.data_pesagem DESC LIMIT 1) p ON true
   WHERE a.tenant_id = p_tenant_id AND a.fazenda_id = p_fazenda_id AND a.deleted_at IS NULL
     AND a.status = 'ATIVO' AND a.romaneio_id IS NULL
   ORDER BY a.brinco, a.id;
END $function$;
REVOKE ALL ON FUNCTION public.get_animais_embarque(uuid, uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.get_animais_embarque(uuid, uuid) TO authenticated;
