-- PCT-35b / FIN-19 (parte 2): o saldo inicial da conta entra no extrato com a data em que a conta passou a valer,
-- não com a data do cadastro. Hoje o gatilho grava sempre "hoje" (fn_conta_bancaria_saldo_inicial), e quem lança uma
-- conta antiga vê o saldo de abertura "nascer" no dia do cadastro e o extrato de meses anteriores sair negativo.
-- Reescreve fn_conta_bancaria_saldo_inicial a partir da definição VIVA (md5 abaixo); coluna nova opcional (NULL = hoje, como antes).
-- Só vale na criação da conta: o extrato é imutável, então uma conta já criada não muda a data do que já gravou
-- (para corrigir: lançar o ajuste de saldo e estornar, ou criar a conta de novo).
-- Cenário: supabase/tests/cenario_pct35b_saldo_inicial.sql
DO $$
BEGIN
    IF md5(pg_get_functiondef('public.fn_conta_bancaria_saldo_inicial()'::regprocedure)) <> 'be1114d4d44ea48362825f8b44b9b578' THEN
        RAISE EXCEPTION 'fn_conta_bancaria_saldo_inicial mudou no banco desde a leitura (md5 esperado be1114d4...): refazer a partir da definição viva.';
    END IF;
END $$;

ALTER TABLE public.contas_bancarias ADD COLUMN IF NOT EXISTS saldo_inicial_data date;

CREATE OR REPLACE FUNCTION public.fn_conta_bancaria_saldo_inicial()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
    v_data date := COALESCE(NEW.saldo_inicial_data, v_hoje);
BEGIN
    IF v_data > v_hoje THEN
        RAISE EXCEPTION 'A data do saldo inicial não pode ser futura.' USING ERRCODE = '22023';
    END IF;
    IF v_data < v_hoje - 3650 THEN
        RAISE EXCEPTION 'A data do saldo inicial está longe demais (mais de 10 anos).' USING ERRCODE = '22023';
    END IF;
    IF NEW.tenant_id IS NOT NULL AND COALESCE(round(NEW.saldo_atual, 2), 0) <> 0 THEN
        INSERT INTO public.movimentos_bancarios (tenant_id, conta_bancaria_id, data, tipo, valor, descricao, origem)
        VALUES (NEW.tenant_id, NEW.id, v_data,
                CASE WHEN NEW.saldo_atual >= 0 THEN 'CREDITO' ELSE 'DEBITO' END,
                abs(round(NEW.saldo_atual, 2)), 'Saldo inicial', 'SALDO_INICIAL');
    END IF;
    RETURN NEW;
END $function$;
