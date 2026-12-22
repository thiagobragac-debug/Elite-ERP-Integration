-- ADM-15: quem já pertence a outra organização só entra numa nova depois de aceitar o convite.
-- Vínculos existentes em tenant_membros não mudam.
CREATE TABLE IF NOT EXISTS public.tenant_convites (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id           uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
  user_id             uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role                text NOT NULL DEFAULT 'USER' CHECK (role IN ('USER', 'ADMIN')),
  perfil_id           uuid REFERENCES public.perfis_usuario(id) ON DELETE SET NULL,
  cargo_id            uuid REFERENCES public.cargos(id) ON DELETE SET NULL,
  fazendas_permitidas uuid[],
  convidado_por       uuid,
  created_at          timestamptz NOT NULL DEFAULT now(),
  expira_em           timestamptz NOT NULL DEFAULT now() + interval '14 days',
  UNIQUE (tenant_id, user_id)
);
-- Só o servidor acessa: listar para o administrador revelaria quais e-mails já têm conta.
ALTER TABLE public.tenant_convites ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.tenant_convites FROM anon, authenticated;

CREATE OR REPLACE FUNCTION public.meus_convites()
RETURNS TABLE(id uuid, organizacao text, papel text, expira_em timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT c.id, t.nome::text, c.role, c.expira_em
    FROM public.tenant_convites c JOIN public.tenants t ON t.id = c.tenant_id
   WHERE c.user_id = auth.uid() AND c.expira_em > now()
   ORDER BY c.created_at;
$$;

CREATE OR REPLACE FUNCTION public.responder_convite(p_id uuid, p_aceitar boolean)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE c public.tenant_convites%ROWTYPE;
BEGIN
  SELECT * INTO c FROM public.tenant_convites
   WHERE id = p_id AND user_id = auth.uid() AND expira_em > now() FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Convite não encontrado ou vencido.' USING ERRCODE = '42501';
  END IF;
  IF p_aceitar THEN
    INSERT INTO public.tenant_membros (user_id, tenant_id, role, perfil_id, cargo_id, fazendas_permitidas)
    VALUES (c.user_id, c.tenant_id, c.role, c.perfil_id, c.cargo_id, c.fazendas_permitidas)
    ON CONFLICT (user_id, tenant_id) DO NOTHING;
  END IF;
  DELETE FROM public.tenant_convites WHERE id = c.id;
END $$;
REVOKE ALL ON FUNCTION public.meus_convites() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.responder_convite(uuid, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.meus_convites() TO authenticated;
GRANT EXECUTE ON FUNCTION public.responder_convite(uuid, boolean) TO authenticated;

-- A exportação da empresa não leva os convites (mesmo motivo acima). Edita a definição viva.
DO $$
DECLARE d text := pg_get_functiondef('public.fn_tenant_export_catalogo()'::regprocedure);
BEGIN
  IF position('tenant_convites' IN d) > 0 THEN RETURN; END IF;
  IF position('''saas_arquivo_fiscal''' IN d) = 0 THEN RAISE EXCEPTION 'fn_tenant_export_catalogo mudou: revisar'; END IF;
  EXECUTE replace(d, '''saas_arquivo_fiscal''', '''saas_arquivo_fiscal'', ''tenant_convites''');
END $$;
