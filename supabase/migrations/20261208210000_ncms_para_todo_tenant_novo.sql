-- NCMs do cadastro de produto: todo tenant precisa do catálogo básico da pecuária.
--
-- O seed de 20260524000002 rodou UMA vez, só para os tenants que existiam naquela data.
-- Qualquer tenant criado depois (ex.: Santa Clara) ficou com estoque_ncms vazio e o
-- formulário de produto mostrava "Erro ao carregar NCMs" para todo cliente novo.
--   1) função que semeia o catálogo (idempotente) para um tenant;
--   2) gatilho em tenants: tenant novo já nasce com o catálogo;
--   3) preenchimento dos tenants que estão sem NCM hoje (só insere, não altera nada).

CREATE OR REPLACE FUNCTION public.seed_ncms_tenant(p_tenant_id uuid)
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
DECLARE
    v_n integer;
BEGIN
    INSERT INTO public.estoque_ncms (tenant_id, codigo, descricao, is_active)
    SELECT p_tenant_id, ncm.codigo, ncm.descricao, true
      FROM (VALUES
        ('2309.90.90', 'Preparações dos tipos utilizados na alimentação de animais (Rações e Suplementos Minerais)'),
        ('1005.90.10', 'Milho em grão (para consumo animal)'),
        ('1201.90.00', 'Soja, mesmo triturada (exceto para semeadura)'),
        ('3002.42.10', 'Vacinas para medicina veterinária'),
        ('3004.90.99', 'Outros medicamentos e antibióticos preparados para fins veterinários'),
        ('3808.91.19', 'Inseticidas, carrapaticidas e acaricidas'),
        ('1209.29.90', 'Sementes de plantas forrageiras (Sementes de Pastagem/Capim)'),
        ('3105.20.00', 'Adubos (fertilizantes) minerais ou químicos NPK'),
        ('7313.00.00', 'Arame farpado, de ferro ou aço (Cercas e Currais)'),
        ('2710.19.21', 'Óleo Diesel (Combustível para maquinário agrícola)'),
        ('0102.21.10', 'Bovinos reprodutores de raça pura (Reprodutores com registro)'),
        ('0102.29.90', 'Outros bovinos vivos (Gado comercial / Corte e recria)')
      ) AS ncm(codigo, descricao)
     WHERE NOT EXISTS (SELECT 1 FROM public.estoque_ncms en
                        WHERE en.tenant_id = p_tenant_id AND en.codigo = ncm.codigo);
    GET DIAGNOSTICS v_n = ROW_COUNT;
    RETURN v_n;
END;
$function$;

-- só o servidor/migrations chamam (tenant novo e preenchimento); usuário não precisa
REVOKE ALL ON FUNCTION public.seed_ncms_tenant(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.seed_ncms_tenant(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.trg_seed_ncms_novo_tenant()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'public'
AS $function$
BEGIN
    PERFORM public.seed_ncms_tenant(NEW.id);
    RETURN NEW;
END;
$function$;

DROP TRIGGER IF EXISTS trg_seed_ncms_novo_tenant ON public.tenants;
CREATE TRIGGER trg_seed_ncms_novo_tenant
    AFTER INSERT ON public.tenants
    FOR EACH ROW EXECUTE FUNCTION public.trg_seed_ncms_novo_tenant();

-- Tenants que hoje estão sem nenhum NCM
SELECT public.seed_ncms_tenant(t.id)
  FROM public.tenants t
 WHERE NOT EXISTS (SELECT 1 FROM public.estoque_ncms e WHERE e.tenant_id = t.id);
