-- Estoque: regras de depósito impostas no servidor (categoria aceita e capacidade máxima).
--
-- Antes: capacidade_maxima e tipo eram só cadastro; a validação existia apenas num RPC morto.
-- Agora, uma ENTRADA em depósito com regra é recusada quando:
--   1) o depósito restringe categorias (depositos.categorias_permitidas, ids de
--      categorias_sistema) e o item não é de uma delas;
--   2) a capacidade máxima estouraria (ocupação = soma dos saldos dos itens cuja unidade é
--      conversível para a unidade da capacidade: kg/g/t, L/ml/m³, ou a mesma unidade).
-- Ficam FORA da regra, porque o estoque já existe fisicamente: estorno (devolução ao
-- depósito) e ajuste automático de inventário.

ALTER TABLE public.depositos ADD COLUMN IF NOT EXISTS categorias_permitidas uuid[];
COMMENT ON COLUMN public.depositos.categorias_permitidas IS
  'Ids (categorias_sistema) das categorias que o depósito aceita. NULL/vazio = qualquer categoria.';

-- unidade -> (grupo, fator para a unidade base do grupo)
CREATE OR REPLACE FUNCTION public.fn_fator_unidade(p_origem text, p_destino text)
RETURNS numeric
LANGUAGE plpgsql
IMMUTABLE
SET search_path TO 'public'
AS $function$
DECLARE
    o text := lower(btrim(COALESCE(p_origem, '')));
    d text := lower(btrim(COALESCE(p_destino, '')));
    go text; gd text; fo numeric; fd numeric;
BEGIN
    IF o = '' OR d = '' THEN
        RETURN NULL;
    END IF;
    SELECT g, f INTO go, fo FROM (VALUES
        ('kg','m',1::numeric), ('g','m',0.001), ('t','m',1000), ('ton','m',1000), ('tonelada','m',1000), ('toneladas','m',1000),
        ('l','v',1), ('lt','v',1), ('litro','v',1), ('litros','v',1), ('ml','v',0.001), ('m³','v',1000), ('m3','v',1000)
    ) AS u(nome, g, f) WHERE u.nome = o;
    SELECT g, f INTO gd, fd FROM (VALUES
        ('kg','m',1::numeric), ('g','m',0.001), ('t','m',1000), ('ton','m',1000), ('tonelada','m',1000), ('toneladas','m',1000),
        ('l','v',1), ('lt','v',1), ('litro','v',1), ('litros','v',1), ('ml','v',0.001), ('m³','v',1000), ('m3','v',1000)
    ) AS u(nome, g, f) WHERE u.nome = d;
    IF go IS NULL AND gd IS NULL THEN
        -- unidades "livres" (un, sc, dose...): só contam se forem exatamente a mesma
        RETURN CASE WHEN o = d THEN 1 ELSE NULL END;
    END IF;
    IF go IS NOT NULL AND gd IS NOT NULL AND go = gd THEN
        RETURN fo / fd;
    END IF;
    RETURN NULL;
END;
$function$;

CREATE OR REPLACE FUNCTION public.fn_valida_regras_deposito()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
DECLARE
    v_dep RECORD;
    v_prod RECORD;
    v_fator numeric;
    v_ocupado numeric;
    v_cat_nome text;
    v_aceitas text;
BEGIN
    IF NEW.tipo IS DISTINCT FROM 'ENTRADA' OR NEW.deposito_id IS NULL THEN
        RETURN NEW;
    END IF;
    -- devolução de estoque já existente e ajuste de inventário não passam pela regra
    IF COALESCE(NEW.observacao, '') LIKE 'estorno_de:%' OR NEW.origem IS NOT DISTINCT FROM 'INVENTARIO' THEN
        RETURN NEW;
    END IF;

    SELECT d.nome, d.capacidade_maxima, d.unidade_capacidade, d.categorias_permitidas
      INTO v_dep
      FROM depositos d WHERE d.id = NEW.deposito_id;
    IF NOT FOUND THEN
        RETURN NEW;
    END IF;

    SELECT p.categoria_id, p.unidade INTO v_prod FROM produtos p WHERE p.id = NEW.produto_id;

    -- 1) categorias aceitas
    IF v_dep.categorias_permitidas IS NOT NULL AND cardinality(v_dep.categorias_permitidas) > 0 THEN
        IF v_prod.categoria_id IS NULL OR NOT (v_prod.categoria_id = ANY (v_dep.categorias_permitidas)) THEN
            SELECT string_agg(c.nome, ', ' ORDER BY c.nome) INTO v_aceitas
              FROM categorias_sistema c WHERE c.id = ANY (v_dep.categorias_permitidas);
            SELECT c.nome INTO v_cat_nome FROM categorias_sistema c WHERE c.id = v_prod.categoria_id;
            RAISE EXCEPTION 'REGRA_DEPOSITO_CATEGORIA: o depósito "%" só aceita itens das categorias: %. Este item é da categoria "%".',
                v_dep.nome, COALESCE(v_aceitas, '?'), COALESCE(v_cat_nome, 'sem categoria')
                USING ERRCODE = 'P0001';
        END IF;
    END IF;

    -- 2) capacidade máxima
    IF COALESCE(v_dep.capacidade_maxima, 0) > 0 THEN
        v_fator := public.fn_fator_unidade(v_prod.unidade, v_dep.unidade_capacidade);
        IF v_fator IS NOT NULL THEN
            -- serializa entradas simultâneas no mesmo depósito (senão duas passam juntas)
            PERFORM pg_advisory_xact_lock(hashtext('cap_dep:' || NEW.deposito_id::text));
            SELECT COALESCE(SUM(s.quantidade * public.fn_fator_unidade(p.unidade, v_dep.unidade_capacidade)), 0)
              INTO v_ocupado
              FROM saldos_estoque s
              JOIN produtos p ON p.id = s.produto_id
             WHERE s.deposito_id = NEW.deposito_id
               AND public.fn_fator_unidade(p.unidade, v_dep.unidade_capacidade) IS NOT NULL;
            IF v_ocupado + NEW.quantidade * v_fator > v_dep.capacidade_maxima THEN
                RAISE EXCEPTION 'REGRA_DEPOSITO_CAPACIDADE: capacidade do depósito "%" excedida (ocupado % de % %; esta entrada soma %).',
                    v_dep.nome, round(v_ocupado, 2), v_dep.capacidade_maxima, COALESCE(v_dep.unidade_capacidade, 'un'),
                    round(NEW.quantidade * v_fator, 2)
                    USING ERRCODE = 'P0001';
            END IF;
        END IF;
    END IF;

    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_01_regras_deposito ON public.movimentacoes_estoque;
CREATE TRIGGER trg_01_regras_deposito
    BEFORE INSERT ON public.movimentacoes_estoque
    FOR EACH ROW EXECUTE FUNCTION public.fn_valida_regras_deposito();
