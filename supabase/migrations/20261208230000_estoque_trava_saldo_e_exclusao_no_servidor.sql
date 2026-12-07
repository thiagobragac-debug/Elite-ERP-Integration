-- Estoque: o cliente não pode mexer no saldo nem "excluir" sem a permissão de exclusão.
--
-- Teste com usuário não-admin (perfil logistica só com read+write) mostrou dois furos:
--   1) UPDATE direto em saldos_estoque (e em produtos.estoque_atual/custo_medio) mudava o saldo
--      sem passar pelo razão. O saldo só pode nascer do razão (rebuild_kardex_fn, SECURITY DEFINER).
--   2) "Excluir" produto/depósito é UPDATE de deleted_at; bastava a permissão write, embora a
--      tela e o DELETE exijam delete.
--
-- Os gatilhos são SECURITY INVOKER e só agem quando o comando vem DIRETO do cliente
-- (current_user = authenticated/anon e pg_trigger_depth() = 1). RPCs SECURITY DEFINER e
-- gatilhos aninhados (razão, kardex) continuam livres.

CREATE OR REPLACE FUNCTION public.trg_estoque_bloqueia_saldo_direto()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF current_user IN ('authenticated', 'anon') AND pg_trigger_depth() = 1 THEN
        RAISE EXCEPTION 'Acesso Negado: o saldo de estoque só muda por movimentação (razão), nunca por edição direta.'
            USING ERRCODE = '42501';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_00_bloqueia_saldo_direto ON public.saldos_estoque;
CREATE TRIGGER trg_00_bloqueia_saldo_direto
    BEFORE INSERT OR UPDATE OR DELETE ON public.saldos_estoque
    FOR EACH ROW EXECUTE FUNCTION public.trg_estoque_bloqueia_saldo_direto();

-- produtos: edição direta não altera estoque_atual/custo_medio (volta ao valor do razão).
-- Restaurar em vez de recusar evita quebrar a edição de cadastro que reenvie um valor velho.
CREATE OR REPLACE FUNCTION public.trg_produtos_protege_saldo_e_exclusao()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF current_user IN ('authenticated', 'anon') AND pg_trigger_depth() = 1 THEN
        NEW.estoque_atual := OLD.estoque_atual;
        NEW.custo_medio   := OLD.custo_medio;

        IF OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL
           AND NOT (fn_pode_modulo('logistica', 'delete') OR fn_pode_modulo('compras', 'delete'))
           AND EXISTS (SELECT 1 FROM movimentacoes_estoque m WHERE m.produto_id = OLD.id) THEN
            RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir itens com histórico de estoque.'
                USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_00_produtos_protege_saldo_e_exclusao ON public.produtos;
CREATE TRIGGER trg_00_produtos_protege_saldo_e_exclusao
    BEFORE UPDATE ON public.produtos
    FOR EACH ROW EXECUTE FUNCTION public.trg_produtos_protege_saldo_e_exclusao();

CREATE OR REPLACE FUNCTION public.trg_depositos_exclusao_exige_delete()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public'
AS $function$
BEGIN
    IF current_user IN ('authenticated', 'anon') AND pg_trigger_depth() = 1
       AND OLD.deleted_at IS NULL AND NEW.deleted_at IS NOT NULL
       AND NOT fn_pode_modulo('logistica', 'delete')
       AND EXISTS (SELECT 1 FROM movimentacoes_estoque m WHERE m.deposito_id = OLD.id) THEN
        RAISE EXCEPTION 'Acesso Negado: seu perfil não tem permissão para excluir depósitos com histórico de estoque.'
            USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_00_depositos_exclusao_exige_delete ON public.depositos;
CREATE TRIGGER trg_00_depositos_exclusao_exige_delete
    BEFORE UPDATE ON public.depositos
    FOR EACH ROW EXECUTE FUNCTION public.trg_depositos_exclusao_exige_delete();
