-- PCT-21 (parte 1/4) — Sanidade: estrutura (SAN-04, SAN-05, SAN-06, SAN-07, SAN-08).
--
-- * sanidade: origem do manejo (manual, protocolo sanitário/reprodutivo, evento reprodutivo, calendário), protocolo,
--   item do calendário e caso clínico. O "tipo" volta a ser só a NATUREZA do manejo (vacina, vermífugo...).
-- * protocolo_sanitario_etapas: natureza, carência de abate e "sem baixa de estoque" por etapa.
-- * calendario_sanitario v2: produto do estoque, natureza, meses de campanha, bloqueia embarque.
-- * casos clínicos: sanidade_doencas (semente do sistema) e sanidade_casos.
-- Atenção: NUNCA aplicar com `supabase db push`. Aplicar com:
--   npx supabase db query --linked -f supabase/migrations/20261231100000_pct21_sanidade_estrutura.sql

-- ─── 1. sanidade ──────────────────────────────────────────────────────────────────────────────
ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS origem text;
ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS protocolo_sanitario_id uuid;
ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS calendario_item_id uuid;
ALTER TABLE public.sanidade ADD COLUMN IF NOT EXISTS caso_id uuid;

-- Backfill da origem (as linhas de hoje) e da natureza das linhas gravadas como "PROTOCOLO".
UPDATE public.sanidade
   SET origem = CASE
        WHEN COALESCE(observacao, '') LIKE '%[PROTOCOLO:%' THEN 'PROTOCOLO_REPRODUTIVO'
        WHEN COALESCE(observacao, '') LIKE '%[REF:%' THEN 'EVENTO_REPRODUTIVO'
        WHEN upper(COALESCE(tipo, '')) = 'PROTOCOLO' THEN 'PROTOCOLO_SANITARIO'
        ELSE 'MANUAL' END
 WHERE origem IS NULL;

UPDATE public.sanidade
   SET tipo = CASE WHEN lower(COALESCE(titulo, '') || ' ' || COALESCE(produto, '')) LIKE '%vacin%'
                   THEN 'vacina' ELSE 'medicamento' END
 WHERE upper(COALESCE(tipo, '')) = 'PROTOCOLO';

ALTER TABLE public.sanidade ALTER COLUMN origem SET DEFAULT 'MANUAL';
ALTER TABLE public.sanidade DROP CONSTRAINT IF EXISTS sanidade_origem_check;
ALTER TABLE public.sanidade ADD CONSTRAINT sanidade_origem_check
    CHECK (origem IS NULL OR origem IN ('MANUAL', 'PROTOCOLO_SANITARIO', 'PROTOCOLO_REPRODUTIVO', 'EVENTO_REPRODUTIVO', 'CALENDARIO'));

CREATE INDEX IF NOT EXISTS idx_sanidade_lote_produto ON public.sanidade (tenant_id, produto_id, lote_produto)
    WHERE lote_produto IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS idx_sanidade_calendario_item ON public.sanidade (tenant_id, calendario_item_id)
    WHERE calendario_item_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_sanidade_caso ON public.sanidade (caso_id) WHERE caso_id IS NOT NULL;

-- ─── 2. Etapas do protocolo sanitário ────────────────────────────────────────────────────────
ALTER TABLE public.protocolo_sanitario_etapas ADD COLUMN IF NOT EXISTS carencia_abate_dias integer;
ALTER TABLE public.protocolo_sanitario_etapas ADD COLUMN IF NOT EXISTS tipo text;
ALTER TABLE public.protocolo_sanitario_etapas ADD COLUMN IF NOT EXISTS sem_baixa boolean NOT NULL DEFAULT false;
ALTER TABLE public.protocolo_sanitario_etapas DROP CONSTRAINT IF EXISTS protocolo_etapas_carencia_check;
ALTER TABLE public.protocolo_sanitario_etapas ADD CONSTRAINT protocolo_etapas_carencia_check
    CHECK (carencia_abate_dias IS NULL OR carencia_abate_dias BETWEEN 0 AND 3650);

-- Natureza padrão pela categoria do protocolo (VACINAÇÃO → vacina; VERMIFUGAÇÃO → vermífugo; demais → medicamento).
UPDATE public.protocolo_sanitario_etapas e
   SET tipo = CASE WHEN upper(COALESCE(t.categoria, '')) LIKE 'VACIN%' THEN 'vacina'
                   WHEN upper(COALESCE(t.categoria, '')) LIKE 'VERMIF%' THEN 'vermifugo'
                   ELSE 'medicamento' END
  FROM public.protocolo_sanitario_templates t
 WHERE t.id = e.template_id AND e.tipo IS NULL;

-- ─── 3. Calendário sanitário v2 ──────────────────────────────────────────────────────────────
ALTER TABLE public.calendario_sanitario ADD COLUMN IF NOT EXISTS produto_id uuid;
ALTER TABLE public.calendario_sanitario ADD COLUMN IF NOT EXISTS tipo text;
ALTER TABLE public.calendario_sanitario ADD COLUMN IF NOT EXISTS mes_campanha integer[];
ALTER TABLE public.calendario_sanitario ADD COLUMN IF NOT EXISTS bloqueia_embarque boolean NOT NULL DEFAULT false;
ALTER TABLE public.calendario_sanitario DROP CONSTRAINT IF EXISTS calendario_sanitario_mes_check;
ALTER TABLE public.calendario_sanitario ADD CONSTRAINT calendario_sanitario_mes_check
    CHECK (mes_campanha IS NULL OR mes_campanha <@ ARRAY[1,2,3,4,5,6,7,8,9,10,11,12]);

-- ─── 4. Casos clínicos ───────────────────────────────────────────────────────────────────────
CREATE TABLE IF NOT EXISTS public.sanidade_doencas (
    id         uuid        NOT NULL DEFAULT gen_random_uuid(),
    tenant_id  uuid        REFERENCES public.tenants(id) ON DELETE CASCADE,   -- NULL = doença do sistema
    nome       text        NOT NULL,
    grupo      text        NOT NULL DEFAULT 'outros',
    ativo      boolean     NOT NULL DEFAULT true,
    created_at timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT sanidade_doencas_pkey PRIMARY KEY (id),
    CONSTRAINT sanidade_doencas_nome_check CHECK (length(btrim(nome)) > 0),
    CONSTRAINT sanidade_doencas_grupo_check CHECK (grupo IN
        ('respiratorio', 'digestivo', 'podal', 'reprodutivo', 'parasitario', 'metabolico', 'traumatico', 'outros'))
);
CREATE UNIQUE INDEX IF NOT EXISTS ux_sanidade_doencas_nome
    ON public.sanidade_doencas (COALESCE(tenant_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(btrim(nome)));

CREATE TABLE IF NOT EXISTS public.sanidade_casos (
    id                  uuid        NOT NULL DEFAULT gen_random_uuid(),
    tenant_id           uuid        NOT NULL REFERENCES public.tenants(id) ON DELETE CASCADE,
    fazenda_id          uuid        REFERENCES public.fazendas(id),
    animal_id           uuid        NOT NULL REFERENCES public.animais(id),
    lote_id_na_abertura uuid,
    doenca_id           uuid        REFERENCES public.sanidade_doencas(id),
    descricao           text,
    data_inicio         date        NOT NULL,
    gravidade           smallint    NOT NULL DEFAULT 1,
    status              text        NOT NULL DEFAULT 'ABERTO',
    data_desfecho       date,
    observacao          text,
    created_by          uuid,
    created_at          timestamptz NOT NULL DEFAULT now(),
    updated_at          timestamptz NOT NULL DEFAULT now(),
    CONSTRAINT sanidade_casos_pkey PRIMARY KEY (id),
    CONSTRAINT sanidade_casos_gravidade_check CHECK (gravidade BETWEEN 1 AND 3),
    CONSTRAINT sanidade_casos_status_check CHECK (status IN ('ABERTO', 'CURADO', 'CRONICO', 'MORTE', 'DESCARTE')),
    CONSTRAINT sanidade_casos_desfecho_check CHECK (data_desfecho IS NULL OR data_desfecho >= data_inicio)
);
CREATE INDEX IF NOT EXISTS idx_sanidade_casos_animal ON public.sanidade_casos (tenant_id, animal_id);
CREATE INDEX IF NOT EXISTS idx_sanidade_casos_lote ON public.sanidade_casos (tenant_id, lote_id_na_abertura, data_inicio);
CREATE INDEX IF NOT EXISTS idx_sanidade_casos_status ON public.sanidade_casos (tenant_id, status);

ALTER TABLE public.sanidade DROP CONSTRAINT IF EXISTS sanidade_caso_id_fkey;
ALTER TABLE public.sanidade ADD CONSTRAINT sanidade_caso_id_fkey FOREIGN KEY (caso_id) REFERENCES public.sanidade_casos(id);
ALTER TABLE public.sanidade DROP CONSTRAINT IF EXISTS sanidade_calendario_item_fkey;
ALTER TABLE public.sanidade ADD CONSTRAINT sanidade_calendario_item_fkey
    FOREIGN KEY (calendario_item_id) REFERENCES public.calendario_sanitario(id) ON DELETE SET NULL;

ALTER TABLE public.sanidade_doencas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sanidade_casos ENABLE ROW LEVEL SECURITY;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.sanidade_doencas, public.sanidade_casos TO authenticated;
GRANT ALL ON public.sanidade_doencas, public.sanidade_casos TO service_role;

DROP POLICY IF EXISTS sanidade_doencas_select ON public.sanidade_doencas;
DROP POLICY IF EXISTS sanidade_doencas_insert ON public.sanidade_doencas;
DROP POLICY IF EXISTS sanidade_doencas_update ON public.sanidade_doencas;
DROP POLICY IF EXISTS sanidade_doencas_delete ON public.sanidade_doencas;
CREATE POLICY sanidade_doencas_select ON public.sanidade_doencas FOR SELECT TO authenticated
    USING (tenant_id IS NULL OR tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
CREATE POLICY sanidade_doencas_insert ON public.sanidade_doencas FOR INSERT TO authenticated
    WITH CHECK (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_sanidade', 'write'));
CREATE POLICY sanidade_doencas_update ON public.sanidade_doencas FOR UPDATE TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_sanidade', 'write'))
    WITH CHECK (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_sanidade', 'write'));
CREATE POLICY sanidade_doencas_delete ON public.sanidade_doencas FOR DELETE TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_sanidade', 'delete'));

DROP POLICY IF EXISTS sanidade_casos_select ON public.sanidade_casos;
DROP POLICY IF EXISTS sanidade_casos_insert ON public.sanidade_casos;
DROP POLICY IF EXISTS sanidade_casos_update ON public.sanidade_casos;
DROP POLICY IF EXISTS sanidade_casos_delete ON public.sanidade_casos;
CREATE POLICY sanidade_casos_select ON public.sanidade_casos FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
CREATE POLICY sanidade_casos_insert ON public.sanidade_casos FOR INSERT TO authenticated
    WITH CHECK (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_sanidade', 'write'));
CREATE POLICY sanidade_casos_update ON public.sanidade_casos FOR UPDATE TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_sanidade', 'write'))
    WITH CHECK (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_sanidade', 'write'));
CREATE POLICY sanidade_casos_delete ON public.sanidade_casos FOR DELETE TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() AND public.fn_pode_modulo('bovinocultura_sanidade', 'delete'));

-- Restrição por fazenda (PCT-05) na tabela com fazenda_id.
DROP POLICY IF EXISTS restricao_fazenda ON public.sanidade_casos;
CREATE POLICY restricao_fazenda ON public.sanidade_casos AS RESTRICTIVE FOR ALL TO authenticated
    USING (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]))
    WITH CHECK (fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
           OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));
DROP TRIGGER IF EXISTS a00_restricao_fazenda ON public.sanidade_casos;
CREATE TRIGGER a00_restricao_fazenda BEFORE INSERT OR UPDATE OR DELETE ON public.sanidade_casos
    FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_fazenda_gatilho();

-- Semente do sistema (revisar com o veterinário; cada fazenda acrescenta as suas).
INSERT INTO public.sanidade_doencas (tenant_id, nome, grupo)
SELECT NULL, v.nome, v.grupo
  FROM (VALUES
    ('Pneumonia / complexo respiratório', 'respiratorio'),
    ('Diarreia / enterite', 'digestivo'),
    ('Acidose ruminal', 'digestivo'),
    ('Timpanismo (empanzinamento)', 'digestivo'),
    ('Coccidiose', 'parasitario'),
    ('Verminose', 'parasitario'),
    ('Tristeza parasitária (babesiose / anaplasmose)', 'parasitario'),
    ('Infestação por carrapato / mosca', 'parasitario'),
    ('Miíase (bicheira)', 'parasitario'),
    ('Pododermatite / problema de casco', 'podal'),
    ('Laminite', 'podal'),
    ('Ceratoconjuntivite (olho)', 'outros'),
    ('Onfalite (umbigo)', 'outros'),
    ('Intoxicação (planta, ureia, outros)', 'metabolico'),
    ('Distúrbio metabólico', 'metabolico'),
    ('Retenção de placenta', 'reprodutivo'),
    ('Metrite', 'reprodutivo'),
    ('Distocia (parto difícil)', 'reprodutivo'),
    ('Aborto', 'reprodutivo'),
    ('Fratura', 'traumatico'),
    ('Lesão / trauma', 'traumatico'),
    ('Picada de cobra', 'traumatico'),
    ('Outra (descrever)', 'outros')
  ) AS v(nome, grupo)
 WHERE NOT EXISTS (SELECT 1 FROM public.sanidade_doencas d WHERE d.tenant_id IS NULL AND lower(btrim(d.nome)) = lower(btrim(v.nome)));

SELECT auth_helpers.suporte_aplicar_restricao();
NOTIFY pgrst, 'reload schema';
