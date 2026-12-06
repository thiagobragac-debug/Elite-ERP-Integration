-- =============================================================================
-- Compras de animais: operações atômicas no servidor + vínculo compra -> contas a pagar
-- (revisão da tela /bovinocultura/compras, 2026-12-06)
--
-- PROBLEMAS QUE ESTA MIGRATION RESOLVE
--   1. Registrar uma compra gravava lote -> animais -> nota -> contas a pagar em
--      chamadas separadas do navegador, com "rollback compensatório". Se a aba fechasse
--      ou a rede caísse no meio, sobravam lote/animais/nota órfãos. Agora é UMA chamada
--      (rpc_registrar_compra_animais) dentro de uma única transação: tudo ou nada.
--   2. Cancelar / excluir uma compra também eram vários comandos soltos. Agora:
--      rpc_cancelar_compra_animais e rpc_excluir_compra_animais (mesma transação).
--   3. contas_pagar não tinha ligação com a compra; o vínculo era só o prefixo da
--      descrição ("Compra de animais #ID8"), que quebra se alguém editar o texto.
--      Nova coluna contas_pagar.compra_id (FK -> lotes_compra, ON DELETE SET NULL).
--
-- O QUE CONTINUA NO NAVEGADOR (de propósito)
--   O cálculo de parcelas, do frete FOB e as validações de negócio continuam em
--   src/pages/Bovinocultura/PurchaseManagement/utils/purchaseRules.ts (única fonte da
--   conta, já coberta por testes). O navegador monta o payload pronto; o servidor só
--   grava tudo junto, confere tenant/permissão, NF duplicada, quantidade e brincos.
--
-- SEGURANÇA
--   SECURITY INVOKER (padrão das RPCs do projeto): a RLS de cada tabela continua valendo.
--   Além disso confere o tenant do usuário logado e a matriz de perfis (fn_pode_modulo):
--   registrar -> 'write', cancelar/excluir -> 'delete' em 'bovinocultura'. Só é cobrado
--   com usuário logado (auth.uid() não nulo); service_role/jobs seguem funcionando.
--
-- IDEMPOTENTE: pode ser reaplicada.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================

-- ---------------------------------------------------------------------------
-- 1) Vínculo contas_pagar -> compra
-- ---------------------------------------------------------------------------
ALTER TABLE public.contas_pagar
    ADD COLUMN IF NOT EXISTS compra_id uuid REFERENCES public.lotes_compra(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_contas_pagar_compra_id
    ON public.contas_pagar (compra_id) WHERE compra_id IS NOT NULL;

COMMENT ON COLUMN public.contas_pagar.compra_id IS
    'Compra de animais (lotes_compra) que originou esta conta; NULL para contas lançadas à mão.';

-- Backfill das contas já geradas pela tela antes desta coluna (casadas pelo prefixo da
-- descrição + mesmo tenant). Em 2026-12-06 não havia nenhuma (lotes_compra vazia).
UPDATE public.contas_pagar cp
   SET compra_id = lc.id
  FROM public.lotes_compra lc
 WHERE cp.compra_id IS NULL
   AND cp.tenant_id = lc.tenant_id
   AND cp.descricao LIKE 'Compra de animais #' || upper(left(lc.id::text, 8)) || '%';

-- ---------------------------------------------------------------------------
-- 2) Interna: valida e desfaz os efeitos de uma compra (contas + animais)
--    Bloqueia se algum animal já saiu do rebanho ou se há parcela paga.
--    Devolve as contagens do que foi desfeito.
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fn_compra_desfazer_efeitos(p_tenant_id uuid, p_lote_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_prefixo   text := 'Compra de animais #' || upper(left(p_lote_id::text, 8));
    v_fora      int;
    v_pagas     int;
    v_contas    int;
    v_animais   int;
BEGIN
    SELECT count(*) INTO v_fora
      FROM public.animais a
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL
       AND upper(coalesce(a.status, '')) NOT IN ('ATIVO', 'QUARENTENA');
    IF v_fora > 0 THEN
        RAISE EXCEPTION '% animal(is) desta compra já foram vendidos, abatidos, movimentados ou baixados. Não é possível desfazer a compra.', v_fora
            USING ERRCODE = 'P0001';
    END IF;

    SELECT count(*) INTO v_pagas
      FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'))
       AND upper(coalesce(c.status, '')) = 'PAGO';
    IF v_pagas > 0 THEN
        RAISE EXCEPTION 'Existem parcelas desta compra já pagas. Estorne o pagamento no Financeiro primeiro.'
            USING ERRCODE = 'P0001';
    END IF;

    DELETE FROM public.contas_pagar c
     WHERE c.tenant_id = p_tenant_id
       AND (c.compra_id = p_lote_id OR (c.compra_id IS NULL AND c.descricao LIKE v_prefixo || '%'));
    GET DIAGNOSTICS v_contas = ROW_COUNT;

    UPDATE public.animais a
       SET deleted_at = now(), status = 'EXCLUIDO'
     WHERE a.tenant_id = p_tenant_id
       AND a.lote_compra_id = p_lote_id
       AND a.deleted_at IS NULL;
    GET DIAGNOSTICS v_animais = ROW_COUNT;

    RETURN jsonb_build_object('contas_removidas', v_contas, 'animais_removidos', v_animais);
END;
$$;

-- ---------------------------------------------------------------------------
-- 3) Registrar compra (lote + animais + nota de entrada + contas a pagar) numa transação
--
--    p_lote    jsonb  campos de lotes_compra (id opcional: o navegador pode gerá-lo para
--                     nomear os brincos provisórios e a descrição das parcelas)
--    p_animais jsonb  array [{brinco, brinco_eletronico, sexo, peso_inicial, peso_atual,
--                     fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
--                     status, origem}]  (tamanho = quantidade_cabecas)
--    p_nota    jsonb  NULL ou {fazenda_id, fornecedor_id, numero_nota, data_emissao,
--                     data_entrada, valor_liquido, valor_total, observacoes}
--    p_contas  jsonb  array [{fazenda_id, fornecedor_id, descricao, valor_total,
--                     data_vencimento}]  (fornecedor_id NULL = conta do frete FOB)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_registrar_compra_animais(
    p_tenant_id uuid,
    p_lote      jsonb,
    p_animais   jsonb,
    p_nota      jsonb DEFAULT NULL,
    p_contas    jsonb DEFAULT '[]'::jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_lote_id   uuid;
    v_nota_id   uuid := NULL;
    v_qtd       int;
    v_nf        text;
    v_forn      uuid;
    v_n_animais int;
    v_n_contas  int := 0;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;
    IF p_lote IS NULL OR jsonb_typeof(p_lote) <> 'object' THEN
        RAISE EXCEPTION 'Dados da compra ausentes.';
    END IF;
    IF p_animais IS NULL OR jsonb_typeof(p_animais) <> 'array' OR jsonb_array_length(p_animais) = 0 THEN
        RAISE EXCEPTION 'Informe os animais da compra.';
    END IF;
    IF p_contas IS NULL THEN
        p_contas := '[]'::jsonb;
    END IF;
    IF jsonb_typeof(p_contas) <> 'array' THEN
        RAISE EXCEPTION 'Contas a pagar em formato inválido.';
    END IF;

    v_lote_id := coalesce(nullif(p_lote->>'id', '')::uuid, gen_random_uuid());
    v_qtd     := (p_lote->>'quantidade_cabecas')::int;
    v_nf      := nullif(btrim(p_lote->>'nota_fiscal'), '');
    v_forn    := nullif(p_lote->>'fornecedor_id', '')::uuid;

    IF v_qtd IS NULL OR v_qtd < 1 THEN
        RAISE EXCEPTION 'Quantidade de cabeças inválida.';
    END IF;
    IF jsonb_array_length(p_animais) <> v_qtd THEN
        RAISE EXCEPTION 'A compra informa % cabeças, mas % animais foram enviados.', v_qtd, jsonb_array_length(p_animais);
    END IF;

    -- NF duplicada para o mesmo fornecedor (corrida entre dois cliques/usuários)
    IF v_nf IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM public.lotes_compra l
                    WHERE l.tenant_id = p_tenant_id AND l.fornecedor_id IS NOT DISTINCT FROM v_forn
                      AND l.nota_fiscal = v_nf) THEN
            RAISE EXCEPTION 'Já existe uma compra com a NF % para este fornecedor.', v_nf USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- Nota de entrada (opcional)
    IF p_nota IS NOT NULL AND jsonb_typeof(p_nota) = 'object' THEN
        IF EXISTS (SELECT 1 FROM public.notas_entrada n
                    WHERE n.tenant_id = p_tenant_id
                      AND n.fornecedor_id IS NOT DISTINCT FROM nullif(p_nota->>'fornecedor_id', '')::uuid
                      AND n.numero_nota = p_nota->>'numero_nota') THEN
            RAISE EXCEPTION 'A NF % deste fornecedor já foi lançada em Notas de Entrada.', p_nota->>'numero_nota'
                USING ERRCODE = 'P0001';
        END IF;
        INSERT INTO public.notas_entrada
            (tenant_id, fazenda_id, fornecedor_id, numero_nota, data_emissao, data_entrada,
             valor_liquido, valor_total, observacoes)
        SELECT p_tenant_id, r.fazenda_id, r.fornecedor_id, r.numero_nota, r.data_emissao,
               coalesce(r.data_entrada, r.data_emissao), r.valor_liquido, r.valor_total, r.observacoes
          FROM jsonb_to_record(p_nota) AS r(
                fazenda_id uuid, fornecedor_id uuid, numero_nota text, data_emissao date,
                data_entrada date, valor_liquido numeric, valor_total numeric, observacoes text)
        RETURNING id INTO v_nota_id;
    END IF;

    -- Lote de compra
    INSERT INTO public.lotes_compra
        (id, tenant_id, fazenda_id, fornecedor_id, data_compra, data_chegada, data_pesagem,
         nota_fiscal, gta_numero, gta_serie, gta_emissao, gta_validade, municipio_origem, uf_origem,
         nome_corretor, comissao_corretor, observacoes, quantidade_cabecas, valor_total,
         valor_desconto, peso_total_kg, peso_medio_kg, preco_arroba, total_arrobas,
         fazenda_destino_id, raca_predominante, categoria_predominante, finalidade,
         transportadora, motorista, placa_veiculo, valor_frete, frete_por_conta,
         exige_quarentena, dias_quarentena, status, integracao_financeira, forma_pagamento,
         valor_entrada, num_parcelas, intervalo_parcelas_dias, data_primeiro_vencimento,
         nota_entrada_id)
    SELECT v_lote_id, p_tenant_id, r.fazenda_id, r.fornecedor_id, r.data_compra, r.data_chegada, r.data_pesagem,
           v_nf, r.gta_numero, r.gta_serie, r.gta_emissao, r.gta_validade, r.municipio_origem, r.uf_origem,
           r.nome_corretor, coalesce(r.comissao_corretor, 0), r.observacoes, v_qtd, coalesce(r.valor_total, 0),
           coalesce(r.valor_desconto, 0), r.peso_total_kg, r.peso_medio_kg, r.preco_arroba, r.total_arrobas,
           r.fazenda_destino_id, r.raca_predominante, r.categoria_predominante, r.finalidade,
           r.transportadora, r.motorista, r.placa_veiculo, r.valor_frete, coalesce(r.frete_por_conta, 'CIF'),
           coalesce(r.exige_quarentena, false), coalesce(r.dias_quarentena, 14), coalesce(r.status, 'PENDENTE'),
           coalesce(r.integracao_financeira, 'new'), coalesce(r.forma_pagamento, 'prazo'),
           r.valor_entrada, coalesce(r.num_parcelas, 1), coalesce(r.intervalo_parcelas_dias, 30),
           r.data_primeiro_vencimento, v_nota_id
      FROM jsonb_to_record(p_lote) AS r(
            fazenda_id uuid, fornecedor_id uuid, data_compra date, data_chegada date, data_pesagem date,
            gta_numero text, gta_serie text, gta_emissao date, gta_validade date, municipio_origem text,
            uf_origem text, nome_corretor text, comissao_corretor numeric, observacoes text,
            valor_total numeric, valor_desconto numeric, peso_total_kg numeric, peso_medio_kg numeric,
            preco_arroba numeric, total_arrobas numeric, fazenda_destino_id uuid, raca_predominante text,
            categoria_predominante text, finalidade text, transportadora text, motorista text,
            placa_veiculo text, valor_frete numeric, frete_por_conta text, exige_quarentena boolean,
            dias_quarentena int, status text, integracao_financeira text, forma_pagamento text,
            valor_entrada numeric, num_parcelas int, intervalo_parcelas_dias int,
            data_primeiro_vencimento date);

    -- Animais (brinco repetido no rebanho estoura o índice único e desfaz tudo)
    INSERT INTO public.animais
        (tenant_id, lote_compra_id, fazenda_id, lote_id, raca, categoria, finalidade, valor_compra,
         origem, status, brinco, brinco_eletronico, sexo, peso_inicial, peso_atual)
    SELECT p_tenant_id, v_lote_id, a.fazenda_id, a.lote_id, a.raca, a.categoria, a.finalidade, a.valor_compra,
           coalesce(a.origem, 'COMPRA'), coalesce(a.status, 'ATIVO'), btrim(a.brinco), a.brinco_eletronico,
           a.sexo, a.peso_inicial, a.peso_atual
      FROM jsonb_to_recordset(p_animais) AS a(
            brinco text, brinco_eletronico text, sexo text, peso_inicial numeric, peso_atual numeric,
            fazenda_id uuid, lote_id uuid, raca text, categoria text, finalidade text,
            valor_compra numeric, status text, origem text);
    GET DIAGNOSTICS v_n_animais = ROW_COUNT;

    -- Contas a pagar (parcelas do vendedor + frete FOB), já vinculadas à compra
    IF jsonb_array_length(p_contas) > 0 THEN
        IF EXISTS (SELECT 1 FROM jsonb_to_recordset(p_contas) AS c(valor_total numeric, data_vencimento date)
                    WHERE c.valor_total IS NULL OR c.valor_total <= 0 OR c.data_vencimento IS NULL) THEN
            RAISE EXCEPTION 'Conta a pagar com valor ou vencimento inválido.';
        END IF;
        INSERT INTO public.contas_pagar
            (tenant_id, fazenda_id, fornecedor_id, descricao, valor_total, data_vencimento, status, compra_id)
        SELECT p_tenant_id, c.fazenda_id, c.fornecedor_id, c.descricao, c.valor_total, c.data_vencimento,
               'PENDENTE', v_lote_id
          FROM jsonb_to_recordset(p_contas) AS c(
                fazenda_id uuid, fornecedor_id uuid, descricao text, valor_total numeric, data_vencimento date);
        GET DIAGNOSTICS v_n_contas = ROW_COUNT;
    END IF;

    RETURN jsonb_build_object(
        'lote_id', v_lote_id,
        'nota_entrada_id', v_nota_id,
        'animais', v_n_animais,
        'contas', v_n_contas
    );
END;
$$;

-- ---------------------------------------------------------------------------
-- 4) Cancelar compra (mantém o histórico; remove animais e contas pendentes)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_cancelar_compra_animais(p_tenant_id uuid, p_lote_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_status text;
    v_ef     jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para cancelar compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.status INTO v_status
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;
    IF upper(coalesce(v_status, '')) = 'CANCELADO' THEN
        RAISE EXCEPTION 'Esta compra já está cancelada.' USING ERRCODE = 'P0001';
    END IF;

    v_ef := public.fn_compra_desfazer_efeitos(p_tenant_id, p_lote_id);

    UPDATE public.lotes_compra SET status = 'CANCELADO'
     WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    RETURN v_ef;
END;
$$;

-- ---------------------------------------------------------------------------
-- 5) Excluir compra (apaga lote, animais, contas pendentes e a nota de entrada gerada)
-- ---------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rpc_excluir_compra_animais(p_tenant_id uuid, p_lote_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = public, pg_temp
AS $$
DECLARE
    v_nota_id uuid;
    v_ef      jsonb;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('bovinocultura', 'delete') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir compras de animais.';
    END IF;
    IF p_tenant_id IS NULL
       OR (auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant inválido para este usuário.';
    END IF;

    SELECT l.nota_entrada_id INTO v_nota_id
      FROM public.lotes_compra l
     WHERE l.id = p_lote_id AND l.tenant_id = p_tenant_id
     FOR UPDATE;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'Compra não encontrada.';
    END IF;

    v_ef := public.fn_compra_desfazer_efeitos(p_tenant_id, p_lote_id);

    DELETE FROM public.lotes_compra WHERE id = p_lote_id AND tenant_id = p_tenant_id;

    IF v_nota_id IS NOT NULL THEN
        DELETE FROM public.notas_entrada WHERE id = v_nota_id AND tenant_id = p_tenant_id;
    END IF;

    RETURN v_ef;
END;
$$;

-- ---------------------------------------------------------------------------
-- 6) Permissões de execução
-- ---------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.fn_compra_desfazer_efeitos(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_cancelar_compra_animais(uuid, uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.rpc_excluir_compra_animais(uuid, uuid) FROM PUBLIC, anon;

GRANT EXECUTE ON FUNCTION public.fn_compra_desfazer_efeitos(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.rpc_registrar_compra_animais(uuid, jsonb, jsonb, jsonb, jsonb) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.rpc_cancelar_compra_animais(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.rpc_excluir_compra_animais(uuid, uuid) TO authenticated, service_role;

NOTIFY pgrst, 'reload schema';
