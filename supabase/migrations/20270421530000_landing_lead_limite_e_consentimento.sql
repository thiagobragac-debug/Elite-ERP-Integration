-- LAN-13: formulário de contato da landing (anon grava direto em saas_leads).
-- Guarda o consentimento (versão e horário do servidor), valida os campos e limita envios em massa.
-- O insert atual da tela continua funcionando; a tela nova manda consent_version.

ALTER TABLE public.saas_leads
  ADD COLUMN IF NOT EXISTS consent_version text,
  ADD COLUMN IF NOT EXISTS consent_at timestamptz,
  ADD COLUMN IF NOT EXISTS ip_hash text;

CREATE INDEX IF NOT EXISTS saas_leads_created_at_idx ON public.saas_leads (created_at);

CREATE OR REPLACE FUNCTION public.fn_saas_lead_protege()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_headers json;
  v_ip text;
BEGIN
  NEW.name := btrim(NEW.name);
  NEW.email := lower(btrim(NEW.email));

  IF char_length(NEW.name) NOT BETWEEN 1 AND 120
     OR char_length(NEW.email) > 160
     OR NEW.email !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' THEN
    RAISE EXCEPTION 'Confira o nome e o e-mail informados.' USING ERRCODE = 'P0001';
  END IF;
  IF char_length(COALESCE(NEW.phone, '')) > 30
     OR char_length(COALESCE(NEW.company_name, '')) > 160
     OR char_length(COALESCE(NEW.notes, '')) > 2100
     OR char_length(COALESCE(NEW.consent_version, '')) > 20 THEN
    RAISE EXCEPTION 'Um dos campos está grande demais.' USING ERRCODE = 'P0001';
  END IF;

  -- o visitante não escolhe situação nem datas
  NEW.status := 'Pendente';
  NEW.created_at := now();
  NEW.consent_at := CASE WHEN NEW.consent_version IS NULL THEN NULL ELSE now() END;

  v_headers := NULLIF(current_setting('request.headers', true), '')::json;
  v_ip := COALESCE(
    NULLIF(btrim(v_headers ->> 'cf-connecting-ip'), ''),
    NULLIF(btrim(split_part(v_headers ->> 'x-forwarded-for', ',', 1)), '')
  );
  NEW.ip_hash := CASE WHEN v_ip IS NULL THEN NULL ELSE md5(v_ip) END;

  -- serializa a contagem para envios simultâneos não passarem juntos
  PERFORM pg_advisory_xact_lock(hashtext('saas_leads_limite'));

  IF (SELECT count(*) FROM saas_leads
       WHERE created_at > now() - interval '1 hour' AND lower(email) = NEW.email) >= 3
     OR (NEW.ip_hash IS NOT NULL AND (SELECT count(*) FROM saas_leads
       WHERE created_at > now() - interval '1 hour' AND ip_hash = NEW.ip_hash) >= 5)
     OR (SELECT count(*) FROM saas_leads WHERE created_at > now() - interval '1 hour') >= 60 THEN
    RAISE EXCEPTION 'Recebemos muitos envios agora há pouco. Tente novamente mais tarde.'
      USING ERRCODE = 'P0001';
  END IF;

  RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.fn_saas_lead_protege() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS tr_saas_lead_protege ON public.saas_leads;
CREATE TRIGGER tr_saas_lead_protege
  BEFORE INSERT ON public.saas_leads
  FOR EACH ROW EXECUTE FUNCTION public.fn_saas_lead_protege();
