-- EST-04: justificativa para compra sem cotação acima do limite da empresa (0 = desligado) e
-- embalagem do mapa de cotação identificada por id (renomear a embalagem não quebra o vínculo).

ALTER TABLE public.pedidos_compra ADD COLUMN IF NOT EXISTS justificativa_sem_cotacao text;

CREATE OR REPLACE FUNCTION public.fn_pedido_exige_justificativa()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_limite numeric;
BEGIN
    IF auth.uid() IS NULL OR NEW.cotacao_id IS NOT NULL THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.valor_total IS NOT DISTINCT FROM OLD.valor_total
       AND NEW.itens IS NOT DISTINCT FROM OLD.itens
       AND NEW.cotacao_id IS NOT DISTINCT FROM OLD.cotacao_id
       AND NEW.justificativa_sem_cotacao IS NOT DISTINCT FROM OLD.justificativa_sem_cotacao THEN
        RETURN NEW;
    END IF;
    SELECT CASE WHEN (settings ->> 'compras_sem_cotacao_ate') ~ '^[0-9]+([.][0-9]+)?$'
                THEN (settings ->> 'compras_sem_cotacao_ate')::numeric END
      INTO v_limite FROM tenants WHERE id = NEW.tenant_id;
    IF coalesce(v_limite, 0) > 0 AND coalesce(NEW.valor_total, 0) > v_limite
       AND length(btrim(coalesce(NEW.justificativa_sem_cotacao, ''))) < 15 THEN
        RAISE EXCEPTION 'JUSTIFICATIVA_SEM_COTACAO: pedido sem cotação acima de R$ % exige justificativa (mínimo de 15 caracteres).',
            replace(trim(to_char(v_limite, 'FM999999999990.00')), '.', ',') USING ERRCODE = '22023';
    END IF;
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_pedido_exige_justificativa ON public.pedidos_compra;
CREATE TRIGGER trg_pedido_exige_justificativa
    BEFORE INSERT OR UPDATE OF itens, valor_total, cotacao_id, justificativa_sem_cotacao ON public.pedidos_compra
    FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_exige_justificativa();
REVOKE ALL ON FUNCTION public.fn_pedido_exige_justificativa() FROM PUBLIC, anon;

ALTER TABLE public.mapas_cotacao
    ADD COLUMN IF NOT EXISTS embalagem_id uuid REFERENCES public.produto_embalagens(id) ON DELETE SET NULL;

CREATE OR REPLACE FUNCTION public.fn_mapa_cotacao_embalagem()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
BEGIN
    IF TG_OP = 'INSERT' OR NEW.unidade IS DISTINCT FROM OLD.unidade OR NEW.produto_id IS DISTINCT FROM OLD.produto_id THEN
        SELECT e.id INTO NEW.embalagem_id FROM produto_embalagens e
         WHERE e.tenant_id = NEW.tenant_id AND e.produto_id = NEW.produto_id AND e.descricao = NEW.unidade
         LIMIT 1;
    END IF;
    RETURN NEW;
END $function$;

DROP TRIGGER IF EXISTS trg_mapa_cotacao_embalagem ON public.mapas_cotacao;
CREATE TRIGGER trg_mapa_cotacao_embalagem BEFORE INSERT OR UPDATE ON public.mapas_cotacao
    FOR EACH ROW EXECUTE FUNCTION public.fn_mapa_cotacao_embalagem();
REVOKE ALL ON FUNCTION public.fn_mapa_cotacao_embalagem() FROM PUBLIC, anon;

UPDATE public.mapas_cotacao m SET embalagem_id = e.id
  FROM public.produto_embalagens e
 WHERE m.embalagem_id IS NULL AND e.tenant_id = m.tenant_id AND e.produto_id = m.produto_id AND e.descricao = m.unidade;

CREATE OR REPLACE FUNCTION public.fn_pedido_preco_cotado()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_grupo uuid;
    v_tol numeric;
    r record;
BEGIN
    IF auth.uid() IS NULL OR NEW.cotacao_id IS NULL OR jsonb_typeof(NEW.itens) IS DISTINCT FROM 'array' THEN
        RETURN NEW;
    END IF;
    IF TG_OP = 'UPDATE' AND NEW.itens IS NOT DISTINCT FROM OLD.itens AND NEW.cotacao_id IS NOT DISTINCT FROM OLD.cotacao_id THEN
        RETURN NEW;
    END IF;
    IF public.fn_pode_modulo('compras_pedidos', 'approve') THEN
        RETURN NEW;
    END IF;
    SELECT grupo_id INTO v_grupo FROM mapas_cotacao WHERE id = NEW.cotacao_id AND tenant_id = NEW.tenant_id;
    SELECT coalesce(nullif(settings->>'compras_tolerancia_preco_pct', '')::numeric, 0) INTO v_tol
      FROM tenants WHERE id = NEW.tenant_id;

    FOR r IN
        WITH cotado AS (
            SELECT m.produto_id::text AS produto_id,
                   max(coalesce(nullif(p->>'price', '')::numeric, nullif(p->>'preco', '')::numeric, 0)
                       / coalesce((SELECT nullif(e.fator, 0) FROM produto_embalagens e
                                    WHERE e.tenant_id = m.tenant_id AND e.produto_id = m.produto_id
                                      AND (e.id = m.embalagem_id OR (m.embalagem_id IS NULL AND e.descricao = m.unidade))
                                    LIMIT 1), 1)) AS preco_base
              FROM mapas_cotacao m, jsonb_array_elements(coalesce(m.dados_fornecedores, '[]'::jsonb)) p
             WHERE m.tenant_id = NEW.tenant_id
               AND (m.id = NEW.cotacao_id OR (v_grupo IS NOT NULL AND m.grupo_id = v_grupo))
               AND p->>'supplier_id' = NEW.fornecedor_id::text
               AND (p->>'isWinner' = 'true' OR p->>'vencedor' = 'true')
             GROUP BY m.produto_id
        )
        SELECT i->>'nome' AS nome, c.preco_base,
               coalesce(nullif(i->>'preco_unitario', '')::numeric, 0)
                 / coalesce(nullif(nullif(i->>'embalagem_fator', '')::numeric, 0), 1) AS preco_pedido
          FROM jsonb_array_elements(NEW.itens) i
          JOIN cotado c ON c.produto_id = i->>'produto_id'
    LOOP
        IF r.preco_base > 0 AND r.preco_pedido > r.preco_base * (1 + coalesce(v_tol, 0) / 100) + 0.0001 THEN
            RAISE EXCEPTION 'PRECO_ACIMA_COTADO: o preço de "%" está acima do cotado. Só um aprovador de Compras pode gravar.',
                coalesce(r.nome, 'item') USING ERRCODE = '42501';
        END IF;
    END LOOP;
    RETURN NEW;
END $function$;
