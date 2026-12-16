-- PCT-36 (FRO-11) — abastecimento: só combustível entra na média e confere a máquina e o tanque.
--  * Itens de Arla e lubrificante lançados no mesmo abastecimento baixam estoque e somam no valor,
--    mas vão para `litros_arla` / `litros_lubrificante` e NÃO entram em `litros` (média de consumo).
--    Quando o abastecimento só tem Arla/óleo, `litros` fica com o total deles (como antes), para o
--    registro continuar existindo.
--  * Combustível diferente do cadastro da máquina (gasolina em trator a diesel, S10 onde pede S500)
--    é recusado com os dois nomes, salvo `payload.confirmar_combustivel = true` (a tela pergunta).
--  * Litros acima de 105% da capacidade do tanque cadastrada são recusados no servidor.
-- Partiu da definição viva de registrar_abastecimento (PCT-28, idempotente). Mantém a checagem de
-- permissão, a sessão de suporte e o reenvio da fila pelo mesmo id.
-- A classe do produto vem de `produtos.tipo_combustivel` (se preenchido) ou do nome.

ALTER TABLE public.produtos ADD COLUMN IF NOT EXISTS tipo_combustivel text;
ALTER TABLE public.produtos DROP CONSTRAINT IF EXISTS produtos_tipo_combustivel_chk;
ALTER TABLE public.produtos ADD CONSTRAINT produtos_tipo_combustivel_chk
    CHECK (tipo_combustivel IS NULL OR tipo_combustivel IN
           ('DIESEL', 'DIESEL_S10', 'DIESEL_S500', 'GASOLINA', 'ETANOL', 'ARLA', 'LUBRIFICANTE'));
ALTER TABLE public.abastecimentos ADD COLUMN IF NOT EXISTS litros_arla numeric NOT NULL DEFAULT 0;
ALTER TABLE public.abastecimentos ADD COLUMN IF NOT EXISTS litros_lubrificante numeric NOT NULL DEFAULT 0;

-- Classe a partir do texto (nome do produto ou combustível cadastrado na máquina).
CREATE OR REPLACE FUNCTION public.fn_frota_classe_combustivel(p_texto text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN t IS NULL OR t = '' THEN NULL
        WHEN t ~ 'arla' THEN 'ARLA'
        WHEN t ~ '(lubrific|leo (de )?(motor|hidr|lubr)|[0-9]+w[ -]?[0-9]+|graxa)' THEN 'LUBRIFICANTE'
        WHEN t ~ 'diesel' AND t ~ 's[ -]?10' THEN 'DIESEL_S10'
        WHEN t ~ 'diesel' AND t ~ 's[ -]?500' THEN 'DIESEL_S500'
        WHEN t ~ 'diesel' THEN 'DIESEL'
        WHEN t ~ 'gasolina' THEN 'GASOLINA'
        WHEN t ~ '(etanol|alcool|lcool)' THEN 'ETANOL'
        ELSE NULL END
    FROM (SELECT lower(btrim(p_texto)) AS t) x
$function$;

-- Dois combustíveis divergem quando são de famílias diferentes, ou S10 × S500 (o "Diesel" genérico serve aos dois).
CREATE OR REPLACE FUNCTION public.fn_frota_combustivel_diverge(p_maquina text, p_produto text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT CASE
        WHEN p_maquina IS NULL OR p_produto IS NULL THEN false
        WHEN p_maquina = p_produto THEN false
        WHEN p_maquina = 'DIESEL' AND p_produto LIKE 'DIESEL%' THEN false
        WHEN p_produto = 'DIESEL' AND p_maquina LIKE 'DIESEL%' THEN false
        ELSE true END
$function$;

CREATE OR REPLACE FUNCTION public.registrar_abastecimento(payload jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := (payload->>'tenant_id')::uuid;
    v_fazenda uuid := NULLIF(payload->>'fazenda_id', '')::uuid;
    v_maquina uuid := NULLIF(payload->>'maquina_id', '')::uuid;
    v_maquina_nome text;
    v_maquina_comb text;
    v_maquina_classe text;
    v_capacidade numeric;
    v_data date := COALESCE(NULLIF(payload->>'data', '')::date, (timezone('America/Sao_Paulo', now()))::date);
    v_interno boolean := COALESCE((payload->>'is_interno')::boolean, TRUE);
    v_confirma boolean := COALESCE((payload->>'confirmar_combustivel')::boolean, FALSE);
    v_item jsonb;
    v_produto record;
    v_classe text;
    v_qtd numeric;
    v_fator numeric;
    v_deposito uuid;
    v_litros numeric := 0;
    v_arla numeric := 0;
    v_lub numeric := 0;
    v_valor numeric := 0;
    v_combustivel text;
    v_primeiro text;
    v_id uuid := COALESCE(NULLIF(payload->>'id', '')::uuid, gen_random_uuid());
    v_existente record;
    v_mov_id uuid;
    v_custo numeric;
    v_hoje date := (timezone('America/Sao_Paulo', now()))::date;
BEGIN
    IF auth.uid() IS NOT NULL AND NOT public.fn_pode_modulo('frota_abastecimento', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para registrar abastecimentos.';
    END IF;
    IF v_tenant IS DISTINCT FROM auth_helpers.get_auth_tenant() AND NOT auth_helpers.suporte_sessao_vigente(v_tenant) THEN
        RAISE EXCEPTION 'Acesso Negado: tenant_id não corresponde à sessão autenticada.';
    END IF;

    -- PCT-28 (FRO-09): reenvio da fila do aparelho — o mesmo id já gravado vale como entregue
    SELECT a.id, a.litros, a.valor_total INTO v_existente FROM abastecimentos a WHERE a.id = v_id AND a.tenant_id = v_tenant;
    IF FOUND THEN
        RETURN jsonb_build_object('success', true, 'id', v_existente.id, 'litros', v_existente.litros, 'valor_total', v_existente.valor_total, 'duplicado', true);
    END IF;

    IF v_maquina IS NULL THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: selecione a máquina ou veículo abastecido.';
    END IF;
    SELECT m.nome, m.combustivel, m.capacidade_tanque INTO v_maquina_nome, v_maquina_comb, v_capacidade
      FROM maquinas m WHERE m.id = v_maquina AND m.tenant_id = v_tenant;
    IF NOT FOUND THEN
        RAISE EXCEPTION 'MAQUINA_OBRIGATORIA: máquina inválida para este cliente.';
    END IF;
    v_maquina_classe := public.fn_frota_classe_combustivel(v_maquina_comb);
    IF v_maquina_classe IN ('ARLA', 'LUBRIFICANTE') THEN
        v_maquina_classe := NULL;   -- cadastro antigo com "Arla 32": não serve de referência de combustível
    END IF;
    IF v_data > v_hoje + 1 THEN
        RAISE EXCEPTION 'DATA_FUTURA: a data do abastecimento (%) está no futuro.', to_char(v_data, 'DD/MM/YYYY');
    END IF;
    IF jsonb_typeof(payload->'itens') IS DISTINCT FROM 'array' OR jsonb_array_length(payload->'itens') = 0 THEN
        RAISE EXCEPTION 'ITENS_OBRIGATORIOS: informe o combustível e a quantidade abastecida.';
    END IF;

    -- cabeçalho primeiro (a baixa do estoque referencia o abastecimento)
    INSERT INTO abastecimentos (id, tenant_id, fazenda_id, maquina_id, data, litros, valor_total, valor_medidor,
                                tipo_combustivel, responsavel, is_interno, fornecedor_id, numero_recibo,
                                origem_abastecimento, tanque_cheio)
    VALUES (v_id, v_tenant, v_fazenda, v_maquina, v_data, 0.0001, 0, NULLIF(payload->>'valor_medidor', '')::numeric,
            NULL, NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), v_interno,
            NULLIF(payload->>'fornecedor_id', '')::uuid, NULLIF(btrim(COALESCE(payload->>'numero_recibo', '')), ''),
            CASE WHEN v_interno THEN 'interno' ELSE 'externo' END,
            COALESCE((payload->>'tanque_cheio')::boolean, FALSE));

    FOR v_item IN SELECT * FROM jsonb_array_elements(payload->'itens') LOOP
        v_qtd := (v_item->>'quantidade')::numeric;
        IF v_qtd IS NULL OR v_qtd <= 0 THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: a quantidade de cada item deve ser maior que zero.';
        END IF;
        SELECT p.id, p.nome, p.unidade, p.tipo_combustivel INTO v_produto
          FROM produtos p
         WHERE p.id = (v_item->>'produto_id')::uuid AND p.tenant_id = v_tenant AND p.deleted_at IS NULL;
        IF NOT FOUND THEN
            RAISE EXCEPTION 'ITENS_OBRIGATORIOS: combustível inválido para este cliente.';
        END IF;
        v_fator := public.fn_fator_unidade(v_produto.unidade, 'L');
        IF v_fator IS NULL THEN
            RAISE EXCEPTION 'UNIDADE_COMBUSTIVEL: o item "%" está em "%" e não pode ser convertido para litros.', v_produto.nome, v_produto.unidade;
        END IF;
        v_classe := COALESCE(v_produto.tipo_combustivel, public.fn_frota_classe_combustivel(v_produto.nome));
        v_primeiro := COALESCE(v_primeiro, v_produto.nome);

        IF v_classe = 'ARLA' THEN
            v_arla := v_arla + v_qtd * v_fator;
        ELSIF v_classe = 'LUBRIFICANTE' THEN
            v_lub := v_lub + v_qtd * v_fator;
        ELSE
            IF NOT v_confirma AND public.fn_frota_combustivel_diverge(v_maquina_classe, v_classe) THEN
                RAISE EXCEPTION 'COMBUSTIVEL_DIVERGENTE: a máquina "%" está cadastrada com "%" e o item lançado é "%". Confirme se foi isso mesmo que abasteceu.',
                    v_maquina_nome, v_maquina_comb, v_produto.nome;
            END IF;
            v_litros := v_litros + v_qtd * v_fator;
            v_combustivel := COALESCE(v_combustivel, v_produto.nome);
        END IF;

        IF v_interno THEN
            v_deposito := NULLIF(v_item->>'deposito_id', '')::uuid;
            IF v_deposito IS NULL THEN
                RAISE EXCEPTION 'DEPOSITO_OBRIGATORIO: informe o tanque de onde sai o combustível.';
            END IF;
            INSERT INTO movimentacoes_estoque (
                tenant_id, fazenda_id, produto_id, deposito_id, tipo, quantidade, data_movimentacao,
                origem_destino, responsavel, observacao
            ) VALUES (
                v_tenant, v_fazenda, v_produto.id, v_deposito, 'SAIDA', v_qtd, v_data,
                'Abastecimento: ' || v_maquina_nome,
                COALESCE(NULLIF(btrim(COALESCE(payload->>'responsavel', '')), ''), 'Sistema'),
                'abastecimento_id:' || v_id::text
            ) RETURNING id, custo_unitario INTO v_mov_id, v_custo;
            v_valor := v_valor + v_qtd * COALESCE(v_custo, 0);
        ELSE
            v_valor := v_valor + v_qtd * COALESCE((v_item->>'custo_unitario')::numeric, 0);
        END IF;
    END LOOP;

    -- só Arla/óleo no lançamento: o registro continua existindo, com o total deles em `litros`
    IF v_litros = 0 THEN
        v_litros := v_arla + v_lub;
        v_combustivel := v_primeiro;
    END IF;

    IF COALESCE(v_capacidade, 0) > 0 AND v_litros > v_capacidade * 1.05 THEN
        RAISE EXCEPTION 'CAPACIDADE_TANQUE: % L passam da capacidade do tanque de "%" (% L). Confira a quantidade.',
            round(v_litros, 1), v_maquina_nome, round(v_capacidade, 1);
    END IF;

    UPDATE abastecimentos
       SET litros = round(v_litros, 3), valor_total = round(v_valor, 2),
           tipo_combustivel = v_combustivel,
           litros_arla = round(v_arla, 3), litros_lubrificante = round(v_lub, 3)
     WHERE id = v_id;

    RETURN jsonb_build_object('success', true, 'id', v_id, 'litros', round(v_litros, 3), 'valor_total', round(v_valor, 2));
END;
$function$;
