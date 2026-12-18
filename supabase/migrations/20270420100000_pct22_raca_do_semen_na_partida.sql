-- PCT-22 (REP-12 c): raça do sêmen na partida, para a cria não nascer "a confirmar" quando o pai é sêmen e não touro cadastrado.
--  1) produtos.raca_semen (texto, opcional): raça do touro doador; só faz sentido em produto da categoria Sêmen.
--  2) fn_pai_da_gestacao (definição viva, md5 0c46b8ce336f5ff5f4cd5a2fe10ebabf): quando a cobertura que gerou a gestação tem
--     semen_produto_id, usa produtos.raca_semen como raça do pai se não houver touro cadastrado com raça, e o nome do produto
--     como identificação do pai se o evento não trouxe touro em texto. reproducao_criar_cria NÃO muda: ela já cruza a raça do pai
--     com a da mãe ('Cruzado (corte)' + composicao_racial) e só marca raca_a_confirmar quando o pai não tem raça.
--  Guarda: aborta se a definição viva mudou desde a leitura. Aplicar com: npx supabase db query --linked -f <este arquivo> (nunca db push).

ALTER TABLE public.produtos ADD COLUMN IF NOT EXISTS raca_semen text;
COMMENT ON COLUMN public.produtos.raca_semen IS 'Raça do touro doador do sêmen (categoria Sêmen). Usada como raça do pai quando a cria nasce de sêmen sem touro cadastrado.';

DO $guarda$
BEGIN
    IF (SELECT md5(pg_get_functiondef(p.oid)) FROM pg_proc p
         WHERE p.proname = 'fn_pai_da_gestacao' AND p.pronamespace = 'public'::regnamespace)
       IS DISTINCT FROM '0c46b8ce336f5ff5f4cd5a2fe10ebabf' THEN
        RAISE EXCEPTION 'fn_pai_da_gestacao mudou no banco desde a leitura (md5 esperado 0c46b8ce...): releia a definição viva antes de aplicar.';
    END IF;
END
$guarda$;

CREATE OR REPLACE FUNCTION public.fn_pai_da_gestacao(p_tenant uuid, p_mae uuid, p_data_parto date, p_touro text DEFAULT NULL::text)
 RETURNS TABLE(touro text, raca text, cadastrado boolean, tipo_concepcao text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
#variable_conflict use_column
DECLARE
    v_mae    RECORD;
    v_antes  date;
    v_toque  RECORD;
    v_c      RECORD;
    v_t      RECORD;
    v_n      int;
    v_ident  text;
    v_id     uuid;
    v_sem    RECORD;
BEGIN
    SELECT a.raca, a.fazenda_id INTO v_mae FROM animais a WHERE a.id = p_mae AND a.tenant_id = p_tenant;

    SELECT max(e.data_evento) INTO v_antes FROM eventos_reprodutivos e
     WHERE e.animal_id = p_mae AND e.tenant_id = p_tenant AND e.deleted_at IS NULL
       AND e.tipo_evento = 'Parto' AND COALESCE(e.status, 'completed') = 'completed' AND e.data_evento < p_data_parto;

    SELECT e.data_evento, e.dias_gestacao, e.data_cobertura INTO v_toque FROM eventos_reprodutivos e
     WHERE e.animal_id = p_mae AND e.tenant_id = p_tenant AND e.deleted_at IS NULL
       AND e.tipo_evento = 'Palpação' AND e.resultado = 'Prenha' AND COALESCE(e.status, 'completed') = 'completed'
       AND e.data_evento < p_data_parto AND e.data_evento > COALESCE(v_antes, p_data_parto - 330)
     ORDER BY e.data_evento DESC, e.created_at DESC LIMIT 1;

    IF v_toque.data_evento IS NOT NULL THEN
        SELECT * INTO v_c FROM public.fn_cobertura_da_gestacao(
            p_tenant, p_mae, v_toque.data_evento, v_toque.dias_gestacao, v_toque.data_cobertura);
    ELSE
        -- Sem toque: conta a gestação da raça para trás a partir do parto.
        SELECT * INTO v_c FROM public.fn_cobertura_da_gestacao(
            p_tenant, p_mae, p_data_parto, public.fn_dias_gestacao(v_mae.raca, p_tenant), NULL);
    END IF;

    tipo_concepcao := CASE WHEN v_c.tipo_evento = 'IATF' THEN 'IATF' WHEN v_c.tipo_evento = 'Monta' THEN 'Monta Natural' END;
    v_ident := COALESCE(p_touro, NULLIF(btrim(COALESCE(v_c.touro, '')), ''));

    -- Touro a campo: se só um touro estava com ela na época da concepção, é o pai.
    IF v_ident IS NULL AND v_c.concepcao IS NOT NULL AND COALESCE(v_c.tipo_evento, 'Monta') = 'Monta' THEN
        SELECT count(DISTINCT COALESCE(t.animal_id::text, lower(t.identificacao))),
               (array_agg(t.animal_id))[1], min(t.identificacao)
          INTO v_n, v_id, v_ident
          FROM estacao_monta_touros t
          JOIN estacoes_monta e ON e.id = t.estacao_id AND e.deleted_at IS NULL
          JOIN estacao_monta_matrizes m ON m.estacao_id = e.id AND m.animal_id = p_mae
         WHERE t.tenant_id = p_tenant
           AND (t.lote_id IS NULL OR t.lote_id = m.lote_id_na_entrada)
           AND v_c.concepcao BETWEEN t.data_entrada - 10 AND COALESCE(t.data_saida, e.data_fim) + 10;
        IF v_n = 1 THEN
            tipo_concepcao := 'Monta Natural';
        ELSE
            v_ident := NULL; v_id := NULL;
        END IF;
    END IF;

    touro := v_ident; cadastrado := false;
    IF v_ident IS NOT NULL THEN
        SELECT a.brinco, a.raca INTO v_t
          FROM animais a
         WHERE a.tenant_id = p_tenant AND a.deleted_at IS NULL
           AND upper(left(COALESCE(a.sexo::text, ''), 1)) = 'M'
           AND (a.id = v_id OR (v_id IS NULL AND (lower(a.brinco) = lower(v_ident) OR lower(COALESCE(a.nome, '')) = lower(v_ident))))
         ORDER BY (a.fazenda_id IS NOT DISTINCT FROM v_mae.fazenda_id) DESC, (a.status = 'ATIVO') DESC, a.created_at DESC LIMIT 1;
        IF FOUND THEN
            touro := v_t.brinco; raca := v_t.raca; cadastrado := true;
        END IF;
    END IF;
    -- REP-12(c): sem touro cadastrado com raça, vale a raça do sêmen usado na cobertura que gerou a gestação
    -- (produtos.raca_semen). Touro cadastrado com raça continua mandando; sêmen sem raça informada segue "a confirmar".
    IF v_c.evento_id IS NOT NULL THEN
        SELECT p.nome AS nome, NULLIF(btrim(COALESCE(p.raca_semen, '')), '') AS raca INTO v_sem
          FROM eventos_reprodutivos e
          JOIN produtos p ON p.id = e.semen_produto_id AND p.tenant_id = p_tenant
         WHERE e.id = v_c.evento_id AND e.tenant_id = p_tenant;
        IF FOUND THEN
            IF touro IS NULL THEN
                touro := v_sem.nome;
            END IF;
            IF NULLIF(btrim(COALESCE(raca, '')), '') IS NULL AND v_sem.raca IS NOT NULL THEN
                raca := v_sem.raca;
            END IF;
        END IF;
    END IF;
    RETURN NEXT;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_pai_da_gestacao(uuid, uuid, date, text) FROM PUBLIC, anon, authenticated;
