-- =============================================================================
-- check_periodo_aberto_fn: ramo de notas_fiscais lia fazenda_id (2026-12-07)
--
-- notas_fiscais não tem fazenda_id (a coluna é company_id). O ramo da tabela na função
-- compartilhada fazia OLD/NEW.fazenda_id, então QUALQUER escrita em notas_fiscais falhava
-- com 'record "new" has no field "fazenda_id"' e a trava de período contábil nunca
-- chegava a rodar para notas. Troca só esse ramo para company_id; os ramos de
-- movimentacoes_estoque, contas_pagar e contas_receber ficam como estão.
-- Atenção: NUNCA aplicar com `supabase db push`.
-- Aplicar com: npx supabase db query --linked -f <este arquivo>
-- =============================================================================
DO $m$
DECLARE
    def text;
    a int;
    b int;
    seg text;
BEGIN
    def := pg_get_functiondef('public.check_periodo_aberto_fn()'::regprocedure);
    a := position($s$ELSIF TG_TABLE_NAME = 'notas_fiscais' THEN$s$ in def);
    IF a = 0 THEN
        RAISE EXCEPTION 'ramo notas_fiscais nao encontrado';
    END IF;
    b := position($s$ELSIF TG_TABLE_NAME = 'contas_pagar'$s$ in def);
    IF b <= a THEN
        RAISE EXCEPTION 'fim do ramo nao encontrado';
    END IF;
    seg := substr(def, a, b - a);
    IF seg NOT LIKE '%OLD.fazenda_id ELSE NEW.fazenda_id%' THEN
        RETURN;  -- idempotente: já corrigido
    END IF;
    seg := replace(seg, 'OLD.fazenda_id ELSE NEW.fazenda_id', 'OLD.company_id ELSE NEW.company_id');
    EXECUTE left(def, a - 1) || seg || substr(def, b);
END
$m$;

NOTIFY pgrst, 'reload schema';
