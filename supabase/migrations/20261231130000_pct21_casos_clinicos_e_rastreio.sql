-- PCT-21 (parte 4/4) — Caso clínico, indicadores por lote e rastreio por partida (SAN-08, SAN-07).
--  * Encerrar caso (cura / crônico). Morte e descarte NÃO se escolhem na mão: vêm da baixa do animal; um gatilho em
--    animais fecha o caso aberto como MORTE/DESCARTE (assim rpc_baixar_animal segue como está).
--  * sanidade_indicadores_lote: morbidade, mortalidade, retratamento, dias em tratamento e custo por caso.
--      cabeças    = animais que já passaram pelo lote (lote atual ou lote de saída), não excluídos;
--      morbidade  = animais distintos com caso aberto no período ÷ cabeças;
--      mortalidade= animais baixados por MORTE no período ÷ cabeças;
--      retratamento = casos com mais de 1 manejo realizado ÷ casos;
--      custo por caso = soma do custo aplicado (sanidade_animais) nos manejos ligados ao caso ÷ casos.
--  * sanidade_animais_por_lote_de_produto: "quais animais receberam a partida X" (recall, reação adversa).
-- Aplicar com: npx supabase db query --linked -f supabase/migrations/20261231130000_pct21_casos_clinicos_e_rastreio.sql

CREATE OR REPLACE FUNCTION public.sanidade_encerrar_caso(p_caso_id uuid, p_status text, p_data date DEFAULT NULL, p_observacao text DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_caso   sanidade_casos%ROWTYPE;
    v_data   date := COALESCE(p_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date);
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura_sanidade', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para encerrar casos clínicos.';
    END IF;
    IF v_tenant IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão sem tenant.';
    END IF;
    IF upper(COALESCE(p_status, '')) NOT IN ('CURADO', 'CRONICO') THEN
        RAISE EXCEPTION 'Desfecho inválido: use CURADO ou CRONICO. Morte e descarte vêm da baixa do animal.';
    END IF;
    SELECT * INTO v_caso FROM sanidade_casos WHERE id = p_caso_id AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Caso clínico não encontrado.';
    END IF;
    PERFORM auth_helpers.exige_fazenda(v_caso.fazenda_id);
    IF v_caso.status NOT IN ('ABERTO', 'CRONICO') THEN
        RAISE EXCEPTION 'Este caso já foi encerrado (%).', v_caso.status;
    END IF;
    IF v_data < v_caso.data_inicio THEN
        RAISE EXCEPTION 'A data do desfecho não pode ser anterior ao início do caso (%).', to_char(v_caso.data_inicio, 'DD/MM/YYYY');
    END IF;
    UPDATE sanidade_casos
       SET status = upper(p_status), data_desfecho = v_data,
           observacao = COALESCE(NULLIF(btrim(COALESCE(p_observacao, '')), ''), observacao), updated_at = now()
     WHERE id = p_caso_id;
END $function$;
REVOKE ALL ON FUNCTION public.sanidade_encerrar_caso(uuid, text, date, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.sanidade_encerrar_caso(uuid, text, date, text) TO authenticated;

-- Baixa do animal fecha o caso aberto.
CREATE OR REPLACE FUNCTION public.trg_animais_baixa_fecha_caso()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $function$
BEGIN
    IF upper(COALESCE(NEW.status, '')) IN ('MORTO', 'DESCARTADO')
       AND upper(COALESCE(OLD.status, '')) IS DISTINCT FROM upper(COALESCE(NEW.status, '')) THEN
        UPDATE sanidade_casos c
           SET status = CASE WHEN upper(NEW.status) = 'MORTO' THEN 'MORTE' ELSE 'DESCARTE' END,
               data_desfecho = GREATEST(c.data_inicio, COALESCE(NEW.baixa_data, (now() AT TIME ZONE 'America/Sao_Paulo')::date)),
               updated_at = now()
         WHERE c.animal_id = NEW.id AND c.status IN ('ABERTO', 'CRONICO');
    END IF;
    RETURN NEW;
END $function$;
DROP TRIGGER IF EXISTS trg_animais_baixa_fecha_caso ON public.animais;
CREATE TRIGGER trg_animais_baixa_fecha_caso AFTER UPDATE OF status ON public.animais
    FOR EACH ROW EXECUTE FUNCTION public.trg_animais_baixa_fecha_caso();

-- Indicadores por lote (p_lote_id nulo = todos os lotes com caso ou morte no período).
CREATE OR REPLACE FUNCTION public.sanidade_indicadores_lote(p_lote_id uuid DEFAULT NULL, p_inicio date DEFAULT NULL, p_fim date DEFAULT NULL)
RETURNS TABLE (lote_id uuid, lote_nome text, cabecas integer, animais_com_caso integer, casos integer,
               morbidade_pct numeric, mortes integer, mortalidade_pct numeric, casos_retratados integer,
               retratamento_pct numeric, custo_total numeric, custo_por_caso numeric)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO 'public' AS $function$
    WITH par AS (
        SELECT COALESCE(p_inicio, date '2000-01-01') AS ini, COALESCE(p_fim, date '2999-12-31') AS fim
    ), cab AS (
        SELECT COALESCE(a.lote_id, a.lote_saida_id) AS lid, count(*)::int AS n
          FROM animais a
         WHERE a.deleted_at IS NULL AND COALESCE(a.lote_id, a.lote_saida_id) IS NOT NULL
           AND (p_lote_id IS NULL OR COALESCE(a.lote_id, a.lote_saida_id) = p_lote_id)
         GROUP BY 1
    ), cs AS (
        SELECT c.lote_id_na_abertura AS lid, c.id, c.animal_id,
               (SELECT count(*) FROM sanidade s WHERE s.caso_id = c.id AND s.deleted_at IS NULL
                   AND upper(s.status) = 'REALIZADO') AS manejos,
               COALESCE((SELECT sum(sa.valor_total_aplicado) FROM sanidade s
                           JOIN sanidade_animais sa ON sa.sanidade_id = s.id AND sa.animal_id = c.animal_id
                          WHERE s.caso_id = c.id AND s.deleted_at IS NULL AND upper(s.status) = 'REALIZADO'), 0) AS custo
          FROM sanidade_casos c, par
         WHERE c.lote_id_na_abertura IS NOT NULL AND c.data_inicio BETWEEN par.ini AND par.fim
           AND (p_lote_id IS NULL OR c.lote_id_na_abertura = p_lote_id)
    ), cs_ag AS (
        SELECT lid, count(*)::int AS casos, count(DISTINCT animal_id)::int AS animais,
               count(*) FILTER (WHERE manejos > 1)::int AS retrat, sum(custo) AS custo
          FROM cs GROUP BY lid
    ), mt AS (
        SELECT COALESCE(a.lote_id, a.lote_saida_id) AS lid, count(*)::int AS mortes
          FROM animais a, par
         WHERE a.deleted_at IS NULL AND upper(COALESCE(a.status, '')) = 'MORTO'
           AND COALESCE(a.lote_id, a.lote_saida_id) IS NOT NULL
           AND a.baixa_data BETWEEN par.ini AND par.fim
           AND (p_lote_id IS NULL OR COALESCE(a.lote_id, a.lote_saida_id) = p_lote_id)
         GROUP BY 1
    )
    SELECT l.id, l.nome, COALESCE(cab.n, 0), COALESCE(cs_ag.animais, 0), COALESCE(cs_ag.casos, 0),
           CASE WHEN COALESCE(cab.n, 0) > 0 THEN round(100.0 * COALESCE(cs_ag.animais, 0) / cab.n, 1) ELSE 0 END,
           COALESCE(mt.mortes, 0),
           CASE WHEN COALESCE(cab.n, 0) > 0 THEN round(100.0 * COALESCE(mt.mortes, 0) / cab.n, 1) ELSE 0 END,
           COALESCE(cs_ag.retrat, 0),
           CASE WHEN COALESCE(cs_ag.casos, 0) > 0 THEN round(100.0 * cs_ag.retrat / cs_ag.casos, 1) ELSE 0 END,
           COALESCE(cs_ag.custo, 0),
           CASE WHEN COALESCE(cs_ag.casos, 0) > 0 THEN round(cs_ag.custo / cs_ag.casos, 2) ELSE 0 END
      FROM lotes l
      LEFT JOIN cab ON cab.lid = l.id
      LEFT JOIN cs_ag ON cs_ag.lid = l.id
      LEFT JOIN mt ON mt.lid = l.id
     WHERE (p_lote_id IS NULL OR l.id = p_lote_id)
       AND (p_lote_id IS NOT NULL OR cs_ag.lid IS NOT NULL OR mt.lid IS NOT NULL)
     ORDER BY COALESCE(cs_ag.casos, 0) DESC, l.nome;
$function$;
GRANT EXECUTE ON FUNCTION public.sanidade_indicadores_lote(uuid, date, date) TO authenticated;

-- Rastreio por partida do frasco.
CREATE OR REPLACE FUNCTION public.sanidade_animais_por_lote_de_produto(p_produto_id uuid, p_lote text)
RETURNS TABLE (manejo_id uuid, data_manejo date, titulo text, animal_id uuid, brinco text, lote_produto text, validade_produto date)
LANGUAGE sql STABLE SECURITY INVOKER SET search_path TO 'public' AS $function$
    SELECT s.id, s.data_manejo, s.titulo, a.id, a.brinco, s.lote_produto, s.validade_produto
      FROM sanidade s
      JOIN sanidade_animais sa ON sa.sanidade_id = s.id
      JOIN animais a ON a.id = sa.animal_id
     WHERE s.produto_id = p_produto_id AND s.deleted_at IS NULL AND upper(s.status) = 'REALIZADO'
       AND lower(btrim(COALESCE(s.lote_produto, ''))) = lower(btrim(COALESCE(p_lote, '')))
     ORDER BY s.data_manejo DESC, a.brinco;
$function$;
GRANT EXECUTE ON FUNCTION public.sanidade_animais_por_lote_de_produto(uuid, text) TO authenticated;

NOTIFY pgrst, 'reload schema';
