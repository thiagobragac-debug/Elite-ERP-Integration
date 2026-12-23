-- Lote 9 da análise de 22/12/2026 (D-02, G-07, F-03).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423900000_estoque_futuro_cancelar_titulo_os_baixada.sql
-- NUNCA usar db push.

-- D-02: saída (e não só entrada) com data futura é recusada; estorno segue livre.
DO $m$
DECLARE d text := replace(pg_get_functiondef('public.fn_movimentacao_prepara'::regproc), E'\r', '');
  velho text := 'v_tipo = ''ENTRADA'' AND NEW.data_movimentacao > v_hoje + 1 THEN';
BEGIN
  IF d LIKE '%/*lote9*/%' THEN RETURN; END IF;
  IF (length(d) - length(replace(d, velho, ''))) <> length(velho) THEN RAISE EXCEPTION 'trecho não encontrado em fn_movimentacao_prepara'; END IF;
  d := replace(d, velho, 'NEW.data_movimentacao > v_hoje + 1 AND COALESCE(NEW.observacao, '''') NOT LIKE ''estorno_de:%'' THEN /*lote9*/');
  d := replace(d, 'a data da entrada (%) está no futuro', 'a data do lançamento (%) está no futuro');
  EXECUTE d;
END $m$;

-- G-07: cancelar título em aberto com motivo. A restrição por fazenda é o gatilho das tabelas.
CREATE OR REPLACE FUNCTION public.financeiro_cancelar_titulo(p_tipo text, p_id uuid, p_motivo text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_tabela text := CASE upper(p_tipo) WHEN 'PAGAR' THEN 'contas_pagar' WHEN 'RECEBER' THEN 'contas_receber' END;
  v_motivo text := btrim(COALESCE(p_motivo, ''));
  v_status text; v_baixado numeric;
BEGIN
  IF auth.uid() IS NULL OR v_tenant IS NULL OR NOT public.fn_pode_modulo('financeiro', 'write') THEN
    RAISE EXCEPTION 'Acesso Negado: seu perfil não pode alterar títulos no Financeiro.' USING ERRCODE = '42501';
  END IF;
  IF v_tabela IS NULL THEN RAISE EXCEPTION 'Tipo de título inválido.'; END IF;
  IF length(v_motivo) < 10 THEN
    RAISE EXCEPTION 'Informe o motivo do cancelamento (mínimo de 10 letras).' USING ERRCODE = '22023';
  END IF;
  EXECUTE format('SELECT COALESCE(status, ''PENDENTE''), COALESCE(valor_baixado, 0) FROM public.%I WHERE id = $1 AND tenant_id = $2 FOR UPDATE', v_tabela)
    INTO v_status, v_baixado USING p_id, v_tenant;
  IF v_status IS NULL THEN RAISE EXCEPTION 'Título não encontrado.' USING ERRCODE = '22023'; END IF;
  IF v_status <> 'PENDENTE' OR v_baixado > 0 THEN
    RAISE EXCEPTION 'Só títulos em aberto e sem baixa podem ser cancelados.' USING ERRCODE = '22023';
  END IF;
  IF public.fn_titulo_origem(upper(p_tipo), p_id) IS NOT NULL THEN
    RAISE EXCEPTION 'Este título veio de outro módulo: cancele ou altere pela origem.' USING ERRCODE = '22023';
  END IF;
  EXECUTE format('UPDATE public.%I SET status = ''CANCELADO'' WHERE id = $1', v_tabela) USING p_id;
  PERFORM public.fn_alcada_audita(v_tenant, v_tabela, p_id, 'UPDATE', 'Título cancelado: ' || v_motivo,
          jsonb_build_object('status', v_status), jsonb_build_object('status', 'CANCELADO', 'motivo', v_motivo));
END
$fn$;
REVOKE EXECUTE ON FUNCTION public.financeiro_cancelar_titulo(text, uuid, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.financeiro_cancelar_titulo(text, uuid, text) TO authenticated, service_role;

-- F-03: máquina baixada (vendida, sucata) não recebe nova ordem de serviço.
CREATE OR REPLACE FUNCTION public.fn_os_maquina_baixada()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  IF EXISTS (SELECT 1 FROM public.maquinas m WHERE m.id = NEW.maquina_id AND m.data_baixa IS NOT NULL
               AND NEW.data_inicio > m.data_baixa) THEN
    RAISE EXCEPTION 'Esta máquina foi baixada: não aceita ordem de serviço depois da data da baixa.' USING ERRCODE = '22023';
  END IF;
  RETURN NEW;
END
$fn$;
DROP TRIGGER IF EXISTS zz_os_maquina_baixada ON public.manutencao_frota;
CREATE TRIGGER zz_os_maquina_baixada BEFORE INSERT ON public.manutencao_frota
  FOR EACH ROW EXECUTE FUNCTION public.fn_os_maquina_baixada();
