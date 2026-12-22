-- Lote 4 da análise de 22/12/2026 (A-07 e G-03).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423300000_horimetro_leitura_e_dre_centro.sql
-- NUNCA usar db push.

-- ── Leitura menor no mesmo dia: antes só se comparava com datas anteriores ──
DO $m$
DECLARE
  v_def  text := replace(pg_get_functiondef('public.fn_abastecimento_valida()'::regprocedure), E'\r', '');
  v_velho text := 'a.valor_medidor IS NOT NULL AND a.data < NEW.data';
BEGIN
  IF v_def LIKE '%/*lote4-mesmo-dia*/%' THEN
    RETURN;
  END IF;
  IF position(v_velho IN v_def) = 0 THEN
    RAISE EXCEPTION 'fn_abastecimento_valida mudou: trecho não encontrado.';
  END IF;
  EXECUTE replace(v_def, v_velho,
    'a.valor_medidor IS NOT NULL AND (a.data < NEW.data OR (TG_OP = ''INSERT'' AND a.data = NEW.data)) /*lote4-mesmo-dia*/');
END
$m$;

-- ── O medidor volta quando a leitura que o definiu é apagada ou corrigida ───
CREATE OR REPLACE FUNCTION public.fn_maquina_reverter_medidor(p_maquina uuid, p_tenant uuid, p_removido numeric)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  m     public.maquinas%ROWTYPE;
  v_km  boolean;
  v_max numeric;
BEGIN
  SELECT * INTO m FROM public.maquinas WHERE id = p_maquina AND tenant_id = p_tenant FOR UPDATE;
  IF NOT FOUND OR p_removido IS NULL OR coalesce(m.medidor_deslocamento, 0) <> 0 THEN
    RETURN;
  END IF;
  v_km := public.fn_maquina_usa_km(m.tipo_medidor);
  -- só mexe se o valor atual veio justamente da leitura removida
  IF (CASE WHEN v_km THEN m.quilometragem_atual ELSE m.horimetro_atual END) IS DISTINCT FROM p_removido THEN
    RETURN;
  END IF;
  SELECT max(v) INTO v_max FROM (
    SELECT max(valor_medidor) v FROM public.abastecimentos WHERE maquina_id = p_maquina AND tenant_id = p_tenant
    UNION ALL
    SELECT max(medidor_final) FROM public.frota_apontamentos WHERE maquina_id = p_maquina AND tenant_id = p_tenant
    UNION ALL
    SELECT max(leitura_medidor) FROM public.frota_checklists
     WHERE maquina_id = p_maquina AND tenant_id = p_tenant AND NOT coalesce(leitura_suspeita, false)
    UNION ALL
    SELECT max(valor_medidor) FROM public.manutencao_frota WHERE maquina_id = p_maquina AND tenant_id = p_tenant
    UNION ALL
    SELECT m.medidor_aquisicao
  ) x;
  -- sem outra leitura não há como saber o valor anterior: fica como está
  IF coalesce(v_max, 0) <= 0 OR v_max >= p_removido THEN
    RETURN;
  END IF;
  IF v_km THEN
    UPDATE public.maquinas SET quilometragem_atual = v_max WHERE id = p_maquina;
  ELSE
    UPDATE public.maquinas SET horimetro_atual = v_max WHERE id = p_maquina;
  END IF;
END
$fn$;
REVOKE ALL ON FUNCTION public.fn_maquina_reverter_medidor(uuid, uuid, numeric) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.trg_frota_reverter_medidor()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_coluna text := TG_ARGV[0];
  v_velho  numeric := (to_jsonb(OLD) ->> v_coluna)::numeric;
BEGIN
  IF TG_OP = 'UPDATE' AND v_velho IS NOT DISTINCT FROM (to_jsonb(NEW) ->> v_coluna)::numeric THEN
    RETURN NULL;
  END IF;
  PERFORM public.fn_maquina_reverter_medidor(OLD.maquina_id, OLD.tenant_id, v_velho);
  RETURN NULL;
END
$fn$;

DROP TRIGGER IF EXISTS zz_reverte_medidor ON public.abastecimentos;
CREATE TRIGGER zz_reverte_medidor AFTER DELETE OR UPDATE OF valor_medidor ON public.abastecimentos
  FOR EACH ROW EXECUTE FUNCTION public.trg_frota_reverter_medidor('valor_medidor');
DROP TRIGGER IF EXISTS zz_reverte_medidor ON public.frota_apontamentos;
CREATE TRIGGER zz_reverte_medidor AFTER DELETE OR UPDATE OF medidor_final ON public.frota_apontamentos
  FOR EACH ROW EXECUTE FUNCTION public.trg_frota_reverter_medidor('medidor_final');
DROP TRIGGER IF EXISTS zz_reverte_medidor ON public.frota_checklists;
CREATE TRIGGER zz_reverte_medidor AFTER DELETE OR UPDATE OF leitura_medidor ON public.frota_checklists
  FOR EACH ROW EXECUTE FUNCTION public.trg_frota_reverter_medidor('leitura_medidor');

-- ── DRE por centro: "Frota: trator" também é do centro "frota" ──────────────
DO $m$
DECLARE
  v_def  text := replace(pg_get_functiondef('public.financeiro_dre(date,date,uuid,text,text)'::regprocedure), E'\r', '');
  v_novo text;
BEGIN
  IF v_def LIKE '%split_part(%' THEN
    RETURN;
  END IF;
  v_novo := regexp_replace(v_def, 'lower\(btrim\(([a-z_]+\.centro[a-z_]*)\)\) = v_cc',
    'v_cc IN (lower(btrim(\1)), btrim(split_part(lower(\1), '':'', 1)))', 'g');
  IF v_novo = v_def THEN
    RAISE EXCEPTION 'financeiro_dre mudou: filtro de centro de custo não encontrado.';
  END IF;
  EXECUTE v_novo;
END
$m$;
