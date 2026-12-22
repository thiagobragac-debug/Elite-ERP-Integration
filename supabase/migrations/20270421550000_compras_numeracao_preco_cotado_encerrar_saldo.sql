-- EST-04/EST-05/EST-10: numeração automática do pedido, preço acima do cotado exige aprovador,
-- encerrar saldo/cancelar pedido com motivo e CNPJ/CPF único comparado só pelos dígitos.

ALTER TABLE public.pedidos_compra
    ADD COLUMN IF NOT EXISTS saldo_encerrado boolean NOT NULL DEFAULT false,
    ADD COLUMN IF NOT EXISTS motivo_encerramento text,
    ADD COLUMN IF NOT EXISTS encerrado_por uuid,
    ADD COLUMN IF NOT EXISTS encerrado_em timestamptz;

CREATE UNIQUE INDEX IF NOT EXISTS pedidos_compra_numero_uniq
    ON public.pedidos_compra (tenant_id, numero_pedido) WHERE coalesce(numero_pedido, '') <> '';

CREATE UNIQUE INDEX IF NOT EXISTS parceiros_documento_uniq
    ON public.parceiros (tenant_id, (regexp_replace(cnpj_cpf, '\D', '', 'g')))
    WHERE coalesce(regexp_replace(cnpj_cpf, '\D', '', 'g'), '') <> '';

CREATE TABLE IF NOT EXISTS public.pedidos_compra_sequencia (
    tenant_id uuid PRIMARY KEY REFERENCES public.tenants(id) ON DELETE CASCADE,
    ultimo bigint NOT NULL DEFAULT 0
);
ALTER TABLE public.pedidos_compra_sequencia ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.pedidos_compra_sequencia FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.rpc_pedido_proximo_numero()
 RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_n bigint;
    v_num text;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('compras_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode criar pedidos de compra.' USING ERRCODE = '42501';
    END IF;
    LOOP
        INSERT INTO pedidos_compra_sequencia AS s (tenant_id, ultimo) VALUES (v_tenant, 1)
        ON CONFLICT (tenant_id) DO UPDATE SET ultimo = s.ultimo + 1
        RETURNING ultimo INTO v_n;
        v_num := 'PC-' || lpad(v_n::text, 6, '0');
        EXIT WHEN NOT EXISTS (SELECT 1 FROM pedidos_compra WHERE tenant_id = v_tenant AND numero_pedido = v_num);
    END LOOP;
    RETURN v_num;
END $function$;

CREATE OR REPLACE FUNCTION public.fn_pedido_preco_cotado()
 RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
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
                                      AND e.descricao = m.unidade LIMIT 1), 1)) AS preco_base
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

DROP TRIGGER IF EXISTS trg_pedido_preco_cotado ON public.pedidos_compra;
CREATE TRIGGER trg_pedido_preco_cotado BEFORE INSERT OR UPDATE OF itens, cotacao_id ON public.pedidos_compra
    FOR EACH ROW EXECUTE FUNCTION public.fn_pedido_preco_cotado();

CREATE OR REPLACE FUNCTION public.rpc_pedido_encerrar_saldo(p_pedido uuid, p_motivo text)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_p record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('compras_pedidos', 'approve') THEN
        RAISE EXCEPTION 'Acesso Negado: encerrar saldo exige permissão de aprovação em Compras.' USING ERRCODE = '42501';
    END IF;
    IF coalesce(btrim(p_motivo), '') = '' THEN RAISE EXCEPTION 'Informe o motivo.'; END IF;
    SELECT id, status, fazenda_id INTO v_p FROM pedidos_compra WHERE id = p_pedido AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pedido não encontrado.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_p.fazenda_id);
    IF v_p.status <> 'partial' THEN RAISE EXCEPTION 'Só pedido recebido parcialmente pode ter o saldo encerrado.'; END IF;
    PERFORM set_config('tauze.pedido_status_interno', '1', true);
    UPDATE pedidos_compra SET status = 'received', saldo_encerrado = true, motivo_encerramento = btrim(p_motivo),
           encerrado_por = auth.uid(), encerrado_em = now()
     WHERE id = p_pedido;
    PERFORM set_config('tauze.pedido_status_interno', '', true);
END $function$;

CREATE OR REPLACE FUNCTION public.rpc_pedido_cancelar(p_pedido uuid, p_motivo text)
 RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_tenant uuid := auth_helpers.get_tenant_efetivo();
    v_p record;
BEGIN
    IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('compras_pedidos', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não pode cancelar pedidos de compra.' USING ERRCODE = '42501';
    END IF;
    IF coalesce(btrim(p_motivo), '') = '' THEN RAISE EXCEPTION 'Informe o motivo.'; END IF;
    SELECT id, status, fazenda_id INTO v_p FROM pedidos_compra WHERE id = p_pedido AND tenant_id = v_tenant FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Pedido não encontrado.'; END IF;
    PERFORM auth_helpers.exige_fazenda(v_p.fazenda_id);
    IF v_p.status NOT IN ('ordered', 'pending_approval', 'partial')
       OR EXISTS (SELECT 1 FROM notas_entrada WHERE pedido_id = p_pedido AND tenant_id = v_tenant) THEN
        RAISE EXCEPTION 'Só pedido aberto e sem nota lançada pode ser cancelado (com nota, encerre o saldo).';
    END IF;
    PERFORM set_config('tauze.pedido_status_interno', '1', true);
    UPDATE pedidos_compra SET status = 'cancelled', motivo_encerramento = btrim(p_motivo),
           encerrado_por = auth.uid(), encerrado_em = now()
     WHERE id = p_pedido;
    PERFORM set_config('tauze.pedido_status_interno', '', true);
END $function$;

REVOKE ALL ON FUNCTION public.rpc_pedido_proximo_numero(), public.rpc_pedido_encerrar_saldo(uuid, text),
    public.rpc_pedido_cancelar(uuid, text), public.fn_pedido_preco_cotado() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.rpc_pedido_proximo_numero(), public.rpc_pedido_encerrar_saldo(uuid, text),
    public.rpc_pedido_cancelar(uuid, text) TO authenticated;

-- definição viva + saldo encerrado
CREATE OR REPLACE FUNCTION public.fn_pedido_recalcula_status(p_tenant uuid, p_pedido uuid)
 RETURNS text
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_ped record;
  v_novo text;
  r record;
  v_rec numeric;
begin
  select status, itens, saldo_encerrado into v_ped
    from pedidos_compra where id = p_pedido and tenant_id = p_tenant for update;
  if not found or v_ped.status not in ('ordered', 'partial', 'received') then
    return null;
  end if;

  if not exists (select 1 from notas_entrada where pedido_id = p_pedido and tenant_id = p_tenant) then
    v_novo := 'ordered';
    update pedidos_compra set saldo_encerrado = false
     where id = p_pedido and tenant_id = p_tenant and saldo_encerrado;
  else
    v_novo := 'received';
    -- Pedido sem itens gravados (antigo): qualquer nota o dá por recebido.
    if jsonb_typeof(v_ped.itens) = 'array' and jsonb_array_length(v_ped.itens) > 0 then
      for r in
        select (e->>'produto_id')::uuid as pid,
               sum(coalesce(nullif(e->>'quantidade', '')::numeric, 0)
                   * greatest(coalesce(nullif(e->>'embalagem_fator', '')::numeric, 1), 0.000001)) as qtd_base
          from jsonb_array_elements(v_ped.itens) e
         where nullif(e->>'produto_id', '') is not null
         group by 1
      loop
        select coalesce(sum(coalesce(i.quantidade_estoque, i.quantidade * coalesce(i.embalagem_fator, 1))), 0)
          into v_rec
          from notas_entrada_itens i
          join notas_entrada n on n.id = i.nota_id
         where n.pedido_id = p_pedido and n.tenant_id = p_tenant and i.produto_id = r.pid;
        if v_rec + 0.0001 < r.qtd_base then
          v_novo := 'partial';
        end if;
      end loop;
    end if;
  end if;

  -- EST-05: saldo encerrado por um aprovador continua recebido enquanto houver nota
  if v_ped.saldo_encerrado and v_novo = 'partial' then
    v_novo := 'received';
  end if;

  perform set_config('tauze.pedido_status_interno', '1', true);
  update pedidos_compra set status = v_novo
   where id = p_pedido and tenant_id = p_tenant and status is distinct from v_novo;
  perform set_config('tauze.pedido_status_interno', '', true);
  return v_novo;
end;
$function$;
