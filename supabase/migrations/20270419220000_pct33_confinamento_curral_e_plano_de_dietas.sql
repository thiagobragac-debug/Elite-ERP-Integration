-- CONF-04: o curral (estrutura fixa: capacidade, área, cocho) vira cadastro próprio; cada ciclo aponta para ele.
-- CONF-05: plano de dietas opcional do ciclo ([{dieta_id, do_dia, ate_dia}]) em confinamento.plano_dietas.
-- iniciar_ciclo_confinamento (guarda md5 da definição viva) aceita curral_id (ou acha/cria o curral pelo nome) e o plano.
CREATE TABLE IF NOT EXISTS public.currais (
    id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id   uuid NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id  uuid NOT NULL REFERENCES public.fazendas(id) ON DELETE CASCADE,
    nome        text NOT NULL CHECK (btrim(nome) <> '' AND length(nome) <= 60),
    capacidade  integer CHECK (capacidade IS NULL OR capacidade > 0),
    area_m2     numeric CHECK (area_m2 IS NULL OR area_m2 > 0),
    cocho_m     numeric CHECK (cocho_m IS NULL OR cocho_m > 0),
    linha       text,
    status      text NOT NULL DEFAULT 'ativo' CHECK (status IN ('ativo', 'inativo')),
    created_at  timestamptz NOT NULL DEFAULT now(),
    updated_at  timestamptz NOT NULL DEFAULT now(),
    deleted_at  timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS ux_currais_nome ON public.currais (tenant_id, fazenda_id, lower(btrim(nome))) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_currais_fazenda ON public.currais (tenant_id, fazenda_id);

ALTER TABLE public.currais ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS currais_select ON public.currais;
CREATE POLICY currais_select ON public.currais FOR SELECT
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
DROP POLICY IF EXISTS currais_insert ON public.currais;
CREATE POLICY currais_insert ON public.currais FOR INSERT
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_confinamento', 'write')));
DROP POLICY IF EXISTS currais_update ON public.currais;
CREATE POLICY currais_update ON public.currais FOR UPDATE
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_confinamento', 'write')))
    WITH CHECK (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_confinamento', 'write')));
DROP POLICY IF EXISTS currais_delete ON public.currais;
CREATE POLICY currais_delete ON public.currais FOR DELETE
    USING (auth_helpers.is_saas_admin() OR (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_confinamento', 'delete')));
DROP POLICY IF EXISTS restricao_fazenda ON public.currais;
CREATE POLICY restricao_fazenda ON public.currais AS RESTRICTIVE FOR ALL
    USING ((fazenda_id IS NULL) OR ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL) OR (fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[])))
    WITH CHECK ((fazenda_id IS NULL) OR ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL) OR (fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[])));
DROP POLICY IF EXISTS suporte_restringe_super_admin ON public.currais;
CREATE POLICY suporte_restringe_super_admin ON public.currais AS RESTRICTIVE FOR ALL
    USING ((NOT (SELECT auth_helpers.is_saas_admin())) OR (tenant_id IS NULL) OR (tenant_id = (SELECT auth_helpers.get_auth_tenant())) OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])))
    WITH CHECK ((NOT (SELECT auth_helpers.is_saas_admin())) OR (tenant_id IS NULL) OR (tenant_id = (SELECT auth_helpers.get_auth_tenant())) OR (tenant_id = ANY ((SELECT auth_helpers.suporte_tenants_vigentes())::uuid[])));
REVOKE ALL ON public.currais FROM anon;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.currais TO authenticated;
DROP TRIGGER IF EXISTS tr_audit_elite ON public.currais;
CREATE TRIGGER tr_audit_elite AFTER INSERT OR DELETE OR UPDATE ON public.currais FOR EACH ROW EXECUTE FUNCTION public.process_audit_log();

ALTER TABLE public.confinamento
    ADD COLUMN IF NOT EXISTS curral_id uuid REFERENCES public.currais(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS plano_dietas jsonb;
CREATE INDEX IF NOT EXISTS idx_confinamento_curral ON public.confinamento (curral_id) WHERE curral_id IS NOT NULL;

-- um curral por nome+fazenda dos ciclos existentes (capacidade do ciclo mais recente)
INSERT INTO public.currais (tenant_id, fazenda_id, nome, capacidade)
SELECT DISTINCT ON (c.tenant_id, c.fazenda_id, lower(btrim(c.nome_curral)))
       c.tenant_id, c.fazenda_id, btrim(c.nome_curral), c.capacidade_animais
  FROM public.confinamento c
 WHERE c.deleted_at IS NULL AND c.fazenda_id IS NOT NULL AND c.tenant_id IS NOT NULL AND btrim(coalesce(c.nome_curral, '')) <> ''
 ORDER BY c.tenant_id, c.fazenda_id, lower(btrim(c.nome_curral)), c.created_at DESC
ON CONFLICT DO NOTHING;
UPDATE public.confinamento c SET curral_id = k.id
  FROM public.currais k
 WHERE c.curral_id IS NULL AND k.tenant_id = c.tenant_id AND k.fazenda_id = c.fazenda_id
   AND lower(btrim(k.nome)) = lower(btrim(c.nome_curral)) AND k.deleted_at IS NULL;

DO $m$
DECLARE
  v_def text;
  p0 text := 'v_id uuid; v_movidos int := 0; v_outro text;';
  p1 text := 'IF v_nome = ''''\s*THEN RAISE EXCEPTION ''Informe o nome do curral\.''; END IF;';
  p2 text := 'especie_id, aptidao_id\)\s+VALUES';
  p3 text := '''bovino'', ''corte''\)';
BEGIN
  v_def := replace(pg_get_functiondef('public.iniciar_ciclo_confinamento(uuid,jsonb,boolean)'::regprocedure), E'\r', '');
  IF md5(v_def) <> '0e476fc0de8f2dde57450a7ac272e278' THEN
    RAISE EXCEPTION 'iniciar_ciclo_confinamento mudou desde o ensaio do CONF-04/05: refazer a partir da definição viva';
  END IF;
  IF (SELECT count(*) FROM regexp_matches(v_def, p0, 'g')) <> 1 OR (SELECT count(*) FROM regexp_matches(v_def, p1, 'g')) <> 1
     OR (SELECT count(*) FROM regexp_matches(v_def, p2, 'g')) <> 1 OR (SELECT count(*) FROM regexp_matches(v_def, p3, 'g')) <> 1 THEN
    RAISE EXCEPTION 'trechos a trocar não são únicos em iniciar_ciclo_confinamento (p0=%, p1=%, p2=%, p3=%)',
      (SELECT count(*) FROM regexp_matches(v_def, p0, 'g')), (SELECT count(*) FROM regexp_matches(v_def, p1, 'g')),
      (SELECT count(*) FROM regexp_matches(v_def, p2, 'g')), (SELECT count(*) FROM regexp_matches(v_def, p3, 'g'));
  END IF;
  v_def := regexp_replace(v_def, p0, 'v_id uuid; v_movidos int := 0; v_outro text; v_curral uuid; v_plano jsonb := p_dados->''plano_dietas'';');
  v_def := regexp_replace(v_def, p1, $r$IF nullif(p_dados->>'curral_id', '') IS NOT NULL THEN
    -- curral cadastrado: o nome vem do cadastro
    SELECT k.id, k.nome INTO v_curral, v_nome FROM public.currais k
     WHERE k.id = (p_dados->>'curral_id')::uuid AND k.tenant_id = p_tenant_id AND k.fazenda_id = v_fazenda
       AND k.deleted_at IS NULL AND k.status = 'ativo';
    IF v_curral IS NULL THEN
      RAISE EXCEPTION 'Curral inválido ou inativo para esta fazenda.';
    END IF;
  ELSIF v_nome = '' THEN
    RAISE EXCEPTION 'Informe o nome do curral.';
  ELSE
    -- nome livre: acha o curral pelo nome ou cadastra um novo
    SELECT k.id INTO v_curral FROM public.currais k
     WHERE k.tenant_id = p_tenant_id AND k.fazenda_id = v_fazenda AND lower(btrim(k.nome)) = lower(v_nome) AND k.deleted_at IS NULL;
    IF v_curral IS NULL THEN
      INSERT INTO public.currais (tenant_id, fazenda_id, nome, capacidade)
      VALUES (p_tenant_id, v_fazenda, v_nome, nullif(p_dados->>'capacidade_animais', '')::int)
      RETURNING id INTO v_curral;
    END IF;
  END IF;
  IF v_plano IS NOT NULL AND jsonb_typeof(v_plano) = 'array' AND jsonb_array_length(v_plano) > 0 THEN
    IF EXISTS (SELECT 1 FROM jsonb_to_recordset(v_plano) AS x(dieta_id uuid, do_dia int, ate_dia int)
                WHERE x.dieta_id IS NULL OR x.do_dia IS NULL OR x.do_dia < 1 OR (x.ate_dia IS NOT NULL AND x.ate_dia < x.do_dia)
                   OR NOT EXISTS (SELECT 1 FROM public.dietas d WHERE d.id = x.dieta_id AND d.tenant_id = p_tenant_id)) THEN
      RAISE EXCEPTION 'Plano de dietas inválido: cada etapa precisa de dieta do cliente, dia inicial a partir de 1 e dia final não menor que o inicial.';
    END IF;
  END IF;$r$);
  v_def := regexp_replace(v_def, p2, 'especie_id, aptidao_id, curral_id, plano_dietas) VALUES');
  v_def := regexp_replace(v_def, p3, $r$'bovino', 'corte', v_curral,
          CASE WHEN jsonb_typeof(v_plano) = 'array' AND jsonb_array_length(v_plano) > 0 THEN v_plano END)$r$);
  EXECUTE v_def;
END
$m$;
REVOKE ALL ON FUNCTION public.iniciar_ciclo_confinamento(uuid, jsonb, boolean) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.iniciar_ciclo_confinamento(uuid, jsonb, boolean) TO authenticated;
