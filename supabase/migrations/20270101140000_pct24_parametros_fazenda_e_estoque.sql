-- PCT-24 (EST-11 e EST-19 parcial): limites por fazenda e tela de parâmetros do estoque.
--  * produto_parametros_fazenda: mínimo, ponto de pedido e máximo por fazenda (valem sobre os do produto).
--  * fn_reposicao_item e listar_insumos passam a usar o limite da fazenda quando existir.
--  * atualizar_parametros_estoque: grava só chaves conhecidas em tenants.settings (admin_config write).

CREATE TABLE IF NOT EXISTS public.produto_parametros_fazenda (
    id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id uuid NOT NULL REFERENCES public.tenants(id),
    fazenda_id uuid NOT NULL REFERENCES public.fazendas(id),
    produto_id uuid NOT NULL REFERENCES public.produtos(id),
    estoque_minimo numeric CHECK (estoque_minimo IS NULL OR estoque_minimo >= 0),
    ponto_pedido numeric CHECK (ponto_pedido IS NULL OR ponto_pedido >= 0),
    estoque_maximo numeric CHECK (estoque_maximo IS NULL OR estoque_maximo >= 0),
    updated_at timestamptz NOT NULL DEFAULT now(),
    UNIQUE (fazenda_id, produto_id)
);
ALTER TABLE public.produto_parametros_fazenda ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS produto_parametros_fazenda_select ON public.produto_parametros_fazenda;
CREATE POLICY produto_parametros_fazenda_select ON public.produto_parametros_fazenda FOR SELECT
  USING (auth_helpers.is_saas_admin() OR tenant_id = auth_helpers.get_auth_tenant());
-- Escrita só pela função salvar_parametros_fazenda (sem política de INSERT/UPDATE/DELETE).

-- Mesma restrição de suporte das demais tabelas (PCT-03g).
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.produto_parametros_fazenda;
CREATE POLICY suporte_restringe_super_admin ON public.produto_parametros_fazenda AS RESTRICTIVE FOR ALL
  USING ((NOT (SELECT auth_helpers.is_saas_admin())) OR tenant_id IS NULL
         OR tenant_id = (SELECT auth_helpers.get_auth_tenant())
         OR tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[]));

DROP TRIGGER IF EXISTS a00_restricao_fazenda ON public.produto_parametros_fazenda;
CREATE TRIGGER a00_restricao_fazenda BEFORE INSERT OR DELETE OR UPDATE ON public.produto_parametros_fazenda
  FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_fazenda_gatilho();

CREATE OR REPLACE FUNCTION public.salvar_parametros_fazenda(
    p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid,
    p_minimo numeric, p_ponto_pedido numeric, p_maximo numeric)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM auth_helpers.exige_fazenda(p_fazenda_id);
    IF NOT (auth_helpers.suporte_sessao_vigente(p_tenant_id)
            OR (p_tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('logistica', 'write'))) THEN
        RAISE EXCEPTION 'Acesso negado: sem permissão para alterar limites de estoque.' USING ERRCODE = '42501';
    END IF;
    IF NOT EXISTS (SELECT 1 FROM fazendas WHERE id = p_fazenda_id AND tenant_id = p_tenant_id)
       OR NOT EXISTS (SELECT 1 FROM produtos WHERE id = p_produto_id AND tenant_id = p_tenant_id) THEN
        RAISE EXCEPTION 'Fazenda ou produto não encontrado para esta empresa.';
    END IF;
    -- tudo em branco = volta a valer o limite do produto
    IF p_minimo IS NULL AND p_ponto_pedido IS NULL AND p_maximo IS NULL THEN
        DELETE FROM produto_parametros_fazenda WHERE fazenda_id = p_fazenda_id AND produto_id = p_produto_id;
        RETURN;
    END IF;
    IF (p_ponto_pedido IS NOT NULL AND p_minimo IS NOT NULL AND p_ponto_pedido < p_minimo)
       OR (p_maximo IS NOT NULL AND p_maximo < COALESCE(p_ponto_pedido, p_minimo, 0)) THEN
        RAISE EXCEPTION 'LIMITES_INVALIDOS: os limites precisam seguir a ordem mínimo ≤ ponto de pedido ≤ máximo.';
    END IF;
    INSERT INTO produto_parametros_fazenda (tenant_id, fazenda_id, produto_id, estoque_minimo, ponto_pedido, estoque_maximo)
    VALUES (p_tenant_id, p_fazenda_id, p_produto_id, p_minimo, p_ponto_pedido, p_maximo)
    ON CONFLICT (fazenda_id, produto_id)
    DO UPDATE SET estoque_minimo = EXCLUDED.estoque_minimo, ponto_pedido = EXCLUDED.ponto_pedido,
                  estoque_maximo = EXCLUDED.estoque_maximo, updated_at = now();
END;
$function$;
REVOKE ALL ON FUNCTION public.salvar_parametros_fazenda(uuid, uuid, uuid, numeric, numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.salvar_parametros_fazenda(uuid, uuid, uuid, numeric, numeric, numeric) TO authenticated;

-- Reposição: limite da fazenda, se houver, vale sobre o do produto.
CREATE OR REPLACE FUNCTION public.fn_reposicao_item(p_tenant_id uuid, p_fazenda_id uuid, p_produto_id uuid)
 RETURNS TABLE (saldo numeric, gatilho numeric, alvo numeric, em_aberto numeric, falta numeric)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_min numeric; v_max numeric; v_pp numeric; v_lote numeric;
    v_saldo numeric; v_aberto numeric; v_falta numeric;
BEGIN
    SELECT COALESCE(pf.estoque_minimo, p.estoque_minimo, 0),
           COALESCE(pf.estoque_maximo, p.estoque_maximo),
           COALESCE(pf.ponto_pedido, p.ponto_pedido), p.lote_compra
      INTO v_min, v_max, v_pp, v_lote
      FROM produtos p
      LEFT JOIN produto_parametros_fazenda pf
             ON pf.produto_id = p.id AND pf.fazenda_id = p_fazenda_id AND pf.tenant_id = p.tenant_id
     WHERE p.id = p_produto_id AND p.tenant_id = p_tenant_id;
    IF NOT FOUND THEN RETURN; END IF;

    SELECT COALESCE(sum(s.quantidade), 0) INTO v_saldo
      FROM saldos_estoque s JOIN depositos d ON d.id = s.deposito_id
     WHERE s.tenant_id = p_tenant_id AND s.produto_id = p_produto_id AND d.fazenda_id = p_fazenda_id;

    SELECT COALESCE(sum(q), 0) INTO v_aberto FROM (
        SELECT COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0) AS q
          FROM solicitacoes_compra sc, jsonb_array_elements(COALESCE(sc.itens, '[]'::jsonb)) e
         WHERE sc.tenant_id = p_tenant_id AND sc.fazenda_id = p_fazenda_id
           AND sc.status IN ('pending', 'approved')
           AND e->>'produto_id' = p_produto_id::text
           AND NOT EXISTS (SELECT 1 FROM pedidos_compra pc
                            WHERE pc.solicitacao_id = sc.id AND pc.status <> 'canceled')
        UNION ALL
        SELECT COALESCE(NULLIF(e->>'quantidade', '')::numeric, 0)
          FROM pedidos_compra pc, jsonb_array_elements(COALESCE(pc.itens, '[]'::jsonb)) e
         WHERE pc.tenant_id = p_tenant_id AND pc.fazenda_id = p_fazenda_id
           AND pc.status = 'ordered'
           AND e->>'produto_id' = p_produto_id::text
    ) x;

    v_falta := COALESCE(v_max, 2 * v_min) - v_saldo - v_aberto;
    IF v_lote IS NOT NULL AND v_lote > 0 AND v_falta > 0 THEN
        v_falta := ceil(v_falta / v_lote) * v_lote;
    END IF;

    saldo := v_saldo;
    gatilho := COALESCE(NULLIF(v_pp, 0), v_min);
    alvo := COALESCE(v_max, 2 * v_min);
    em_aberto := v_aberto;
    falta := GREATEST(v_falta, 0);
    RETURN NEXT;
END;
$function$;

-- Lista de insumos: com fazenda escolhida, mínimo/ponto/máximo são os da fazenda (quando existirem).
CREATE OR REPLACE FUNCTION public.listar_insumos(
    p_tenant_id uuid, p_fazenda_id uuid DEFAULT NULL, p_busca text DEFAULT NULL, p_tipo text DEFAULT 'all',
    p_categorias text[] DEFAULT NULL, p_status text DEFAULT 'all',
    p_saldo_min numeric DEFAULT NULL, p_saldo_max numeric DEFAULT NULL,
    p_custo_min numeric DEFAULT NULL, p_custo_max numeric DEFAULT NULL,
    p_limite integer DEFAULT 12, p_deslocamento integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_busca text := NULLIF(btrim(COALESCE(p_busca, '')), '');
    v_res jsonb;
BEGIN
    p_fazenda_id := auth_helpers.fazenda_efetiva(p_fazenda_id);
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_ler_estoque() THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para consultar o estoque.' USING ERRCODE = '42501';
    END IF;
    IF auth.uid() IS NOT NULL AND p_tenant_id IS DISTINCT FROM auth_helpers.get_auth_tenant()
       AND NOT auth_helpers.suporte_sessao_vigente(p_tenant_id) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant invalido para este usuario.' USING ERRCODE = '42501';
    END IF;

    WITH base AS (
        SELECT p.*, c.nome AS categoria_nome,
               COALESCE(pf.estoque_minimo, p.estoque_minimo) AS min_ef,
               COALESCE(pf.estoque_maximo, p.estoque_maximo) AS max_ef,
               COALESCE(pf.ponto_pedido, p.ponto_pedido) AS pp_ef,
               (pf.id IS NOT NULL) AS limites_da_fazenda,
               CASE WHEN p_fazenda_id IS NULL THEN COALESCE(p.estoque_atual, 0)
                    ELSE COALESCE((SELECT sum(s.quantidade) FROM saldos_estoque s
                                     JOIN depositos d ON d.id = s.deposito_id
                                    WHERE s.tenant_id = p.tenant_id AND s.produto_id = p.id
                                      AND d.fazenda_id = p_fazenda_id), 0) END AS saldo
          FROM produtos p
          LEFT JOIN categorias_sistema c ON c.id = p.categoria_id
          LEFT JOIN produto_parametros_fazenda pf
                 ON pf.produto_id = p.id AND pf.fazenda_id = p_fazenda_id AND pf.tenant_id = p.tenant_id
         WHERE p.tenant_id = p_tenant_id AND p.deleted_at IS NULL
           AND (p_tipo IS NULL OR p_tipo = 'all' OR p.tipo = p_tipo)
           AND (v_busca IS NULL OR p.nome ILIKE '%' || v_busca || '%' OR p.ean ILIKE '%' || v_busca || '%'
                OR p.marca ILIKE '%' || v_busca || '%')
           AND (p_categorias IS NULL OR cardinality(p_categorias) = 0 OR c.nome = ANY (p_categorias))
           AND (p_custo_min IS NULL OR COALESCE(p.custo_medio, 0) >= p_custo_min)
           AND (p_custo_max IS NULL OR COALESCE(p.custo_medio, 0) <= p_custo_max)
    ), filtrada AS (
        SELECT * FROM base b
         WHERE (p_saldo_min IS NULL OR b.saldo >= p_saldo_min)
           AND (p_saldo_max IS NULL OR b.saldo <= p_saldo_max)
           AND (p_status IS NULL OR p_status = 'all'
                OR (p_status = 'critico' AND b.tipo <> 'servico' AND b.saldo <= COALESCE(b.min_ef, 0))
                OR (p_status = 'normal'  AND b.tipo <> 'servico' AND b.saldo >  COALESCE(b.min_ef, 0)))
    )
    SELECT jsonb_build_object(
        'total', (SELECT count(*) FROM filtrada),
        'rows', COALESCE((SELECT jsonb_agg(to_jsonb(x)) FROM (
                    SELECT f.id, f.nome, f.categoria_id, f.categoria_nome AS categoria, f.unidade,
                           f.saldo AS estoque_atual, f.estoque_atual AS estoque_total_empresa,
                           f.min_ef AS estoque_minimo, f.max_ef AS estoque_maximo, f.pp_ef AS ponto_pedido,
                           f.limites_da_fazenda, f.lote_compra, f.prazo_reposicao_dias,
                           f.custo_medio, f.is_purchasable, f.is_sellable, f.is_storable, f.is_active, f.descricao, f.ean, f.ncm,
                           f.marca, f.localizacao, f.tipo, f.controla_lote, f.codigo_servico_lc116,
                           f.codigo_tributacao_nacional, f.cnae_associado
                      FROM filtrada f ORDER BY f.nome
                     LIMIT GREATEST(COALESCE(p_limite, 12), 1) OFFSET GREATEST(COALESCE(p_deslocamento, 0), 0)) x), '[]'::jsonb))
      INTO v_res;
    RETURN v_res;
END;
$function$;

-- Parâmetros do estoque (EST-19): só chaves conhecidas.
CREATE OR REPLACE FUNCTION public.atualizar_parametros_estoque(p_settings jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_auth_tenant();
    v_novo jsonb := '{}'::jsonb;
    v_chave text;
    v_val jsonb;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso negado: seu perfil não pode alterar os parâmetros do estoque.' USING ERRCODE = '42501';
    END IF;
    IF p_settings IS NULL OR jsonb_typeof(p_settings) <> 'object' THEN
        RAISE EXCEPTION 'Parâmetros inválidos.';
    END IF;
    FOR v_chave, v_val IN SELECT * FROM jsonb_each(p_settings) LOOP
        IF v_chave IN ('allow_negative_stock', 'permitir_consumo_vencido') THEN
            IF jsonb_typeof(v_val) <> 'boolean' THEN RAISE EXCEPTION 'O parâmetro "%" aceita só sim ou não.', v_chave; END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSIF v_chave = 'inventario_aprovacao_acima_de' THEN
            IF jsonb_typeof(v_val) <> 'number' OR (v_val #>> '{}')::numeric < 0 THEN
                RAISE EXCEPTION 'O limite de aprovação do inventário deve ser um valor em reais, zero ou maior.';
            END IF;
            v_novo := v_novo || jsonb_build_object(v_chave, v_val);
        ELSE
            RAISE EXCEPTION 'Parâmetro desconhecido: %', v_chave;
        END IF;
    END LOOP;
    UPDATE tenants SET settings = COALESCE(settings, '{}'::jsonb) || v_novo WHERE id = v_tenant;
    RETURN v_novo;
END;
$function$;
REVOKE ALL ON FUNCTION public.atualizar_parametros_estoque(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.atualizar_parametros_estoque(jsonb) TO authenticated;
