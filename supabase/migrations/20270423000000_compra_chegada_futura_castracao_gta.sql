-- Lote 1 da análise de 22/12/2026 (A-01 e B-02).
-- Como aplicar: supabase db query --linked -f supabase/migrations/20270423000000_compra_chegada_futura_castracao_gta.sql
-- NUNCA usar db push.
--
-- A-01: a "previsão de chegada" (lotes_compra.data_chegada antes da chegada) virava data de entrada
--       dos animais e o gatilho recusava data futura: a compra inteira era desfeita.
-- B-02: a compra gravava todo macho como inteiro; a GTA vencida ou incoerente só era barrada na tela.

-- ── A-01: previsão futura não é data de entrada ─────────────────────────────
CREATE OR REPLACE FUNCTION public.trg_animal_data_entrada()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
DECLARE
  v_hoje date := (now() AT TIME ZONE 'America/Sao_Paulo')::date;
BEGIN
  IF TG_OP = 'INSERT' AND NEW.data_entrada IS NULL THEN
    SELECT COALESCE(
             CASE WHEN lc.data_chegada <= v_hoje THEN lc.data_chegada END,
             lc.data_compra,
             CASE WHEN NEW.origem ILIKE 'nasc%' THEN NEW.data_nascimento END,
             (COALESCE(NEW.created_at, now()) AT TIME ZONE 'America/Sao_Paulo')::date)
      INTO NEW.data_entrada
      FROM (SELECT 1) x
      LEFT JOIN public.lotes_compra lc ON lc.id = NEW.lote_compra_id;
    IF NEW.data_nascimento IS NOT NULL AND NEW.data_entrada < NEW.data_nascimento THEN
      NEW.data_entrada := NEW.data_nascimento;
    END IF;
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.data_nascimento IS DISTINCT FROM OLD.data_nascimento
     AND NEW.data_nascimento IS NOT NULL AND NEW.origem ILIKE 'nasc%'
     AND NEW.data_entrada IS NOT DISTINCT FROM OLD.data_entrada
     AND NEW.data_entrada IS NOT NULL
     AND (NEW.data_entrada = OLD.data_nascimento OR NEW.data_entrada < NEW.data_nascimento) THEN
    NEW.data_entrada := NEW.data_nascimento;
  END IF;

  IF NEW.data_entrada IS NOT NULL AND NEW.data_entrada > v_hoje THEN
    RAISE EXCEPTION 'A data de entrada do animal (%) está no futuro. Informe hoje ou uma data passada.',
      to_char(NEW.data_entrada, 'DD/MM/YYYY') USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END
$fn$;

-- Chegada registrada depois da compra: quem entrou com a data da compra passa a ter a da chegada.
CREATE OR REPLACE FUNCTION public.trg_compra_chegada_ajusta_entrada()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  UPDATE public.animais a
     SET data_entrada = NEW.data_chegada
   WHERE a.tenant_id = NEW.tenant_id
     AND a.lote_compra_id = NEW.id
     AND a.deleted_at IS NULL
     AND a.data_entrada = NEW.data_compra;
  RETURN NULL;
END
$fn$;

DROP TRIGGER IF EXISTS trg_compra_chegada_ajusta_entrada ON public.lotes_compra;
CREATE TRIGGER trg_compra_chegada_ajusta_entrada
  AFTER UPDATE OF status ON public.lotes_compra
  FOR EACH ROW
  WHEN (upper(NEW.status) IN ('CONCLUIDO', 'CONCLUÍDO')
        AND upper(coalesce(OLD.status, '')) NOT IN ('CONCLUIDO', 'CONCLUÍDO')
        AND NEW.data_chegada > NEW.data_compra)
  EXECUTE FUNCTION public.trg_compra_chegada_ajusta_entrada();

-- ── B-02: GTA coerente no servidor (não exige GTA; recusa a informada errada) ──
CREATE OR REPLACE FUNCTION public.trg_compra_valida_gta()
RETURNS trigger
LANGUAGE plpgsql
SET search_path TO 'public', 'pg_temp'
AS $fn$
BEGIN
  IF NEW.gta_validade IS NULL THEN
    RETURN NEW;
  END IF;
  IF NEW.gta_emissao IS NOT NULL AND NEW.gta_validade < NEW.gta_emissao THEN
    RAISE EXCEPTION 'A validade da GTA não pode ser anterior à emissão.' USING ERRCODE = 'P0001';
  END IF;
  IF NEW.gta_validade < COALESCE(NEW.data_chegada, NEW.data_compra) THEN
    RAISE EXCEPTION 'GTA vencida: a validade é anterior à chegada dos animais. Corrija a GTA.'
      USING ERRCODE = 'P0001';
  END IF;
  RETURN NEW;
END
$fn$;

DROP TRIGGER IF EXISTS trg_compra_valida_gta ON public.lotes_compra;
CREATE TRIGGER trg_compra_valida_gta
  BEFORE INSERT OR UPDATE OF gta_validade, gta_emissao ON public.lotes_compra
  FOR EACH ROW EXECUTE FUNCTION public.trg_compra_valida_gta();

-- ── B-02: a RPC de compra passa a gravar animais.castrado ───────────────────
DO $m$
DECLARE
  v_def  text := replace(pg_get_functiondef('public.rpc_registrar_compra_animais(uuid,jsonb,jsonb,jsonb,jsonb)'::regprocedure), E'\r', '');
  v_novo text;
BEGIN
  IF v_def LIKE '%/*lote1-castrado*/%' THEN
    RETURN;
  END IF;
  v_novo := regexp_replace(v_def,
    '(data_nascimento, data_nascimento_estimada)\)(\s+SELECT p_tenant_id, v_lote_id)',
    '\1, castrado)\2');
  v_novo := regexp_replace(v_novo,
    '(coalesce\(a\.data_nascimento IS NOT NULL AND a\.data_nascimento_estimada, false\))(\s+FROM jsonb_to_recordset\(p_animais\))',
    E'\\1,\n           coalesce(a.castrado, false) AND upper(btrim(a.sexo)) = ''M'' /*lote1-castrado*/\\2');
  v_novo := regexp_replace(v_novo,
    '(data_nascimento date, data_nascimento_estimada boolean)\)',
    '\1, castrado boolean)');
  IF (length(v_novo) - length(replace(v_novo, 'castrado', ''))) / 8
     < (length(v_def) - length(replace(v_def, 'castrado', ''))) / 8 + 4 THEN
    RAISE EXCEPTION 'rpc_registrar_compra_animais mudou: trechos esperados não encontrados.';
  END IF;
  EXECUTE v_novo;
END
$m$;
