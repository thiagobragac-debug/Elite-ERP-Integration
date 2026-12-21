-- LIVE-17 (parte 2, 2026-12-21): lotes_compra e romaneios liberavam a leitura a qualquer usuário do tenant
-- (a policy restritiva leitura_rebanho só exige ler o MÓDULO, que o perfil de campo tem). Aqui a leitura
-- passa a exigir a TELA correspondente ou um dos módulos que legitimamente consultam esses dados.
--  * lotes_compra: bovinocultura_compras:read, ou ler Compras, Comercial ou Financeiro.
--  * romaneios: bovinocultura_romaneios:read, ou ler Comercial, Financeiro ou a tela Fretes da Frota
--    (frota_fretes:read; a Frota lê romaneios para o frete).
-- fn_pode_modulo usa a chave EXATA da tela antes da do módulo-pai; admin e saas_admin seguem liberados.
-- Só troca a policy permissiva de SELECT dessas duas tabelas; as demais policies não mudam.

DROP POLICY IF EXISTS lotes_compra_select ON public.lotes_compra;
CREATE POLICY lotes_compra_select ON public.lotes_compra
  FOR SELECT TO authenticated
  USING (
    auth_helpers.is_saas_admin()
    OR (
      tenant_id = auth_helpers.get_auth_tenant()
      AND (
        (SELECT public.fn_pode_modulo('bovinocultura_compras', 'read'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('compras'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('comercial'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('financeiro'))
      )
    )
  );

DROP POLICY IF EXISTS romaneios_select ON public.romaneios;
CREATE POLICY romaneios_select ON public.romaneios
  FOR SELECT TO authenticated
  USING (
    auth_helpers.is_saas_admin()
    OR (
      tenant_id = auth_helpers.get_auth_tenant()
      AND (
        (SELECT public.fn_pode_modulo('bovinocultura_romaneios', 'read'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('comercial'))
        OR (SELECT public.fn_pode_ler_modulo_ou_tela('financeiro'))
        OR (SELECT public.fn_pode_modulo('frota_fretes', 'read'))
      )
    )
  );

-- Modelo Capataz / Vaqueiro: sem a tela de Fretes (frota_fretes), para não herdar a leitura de romaneios pela Frota.
-- Clientes novos: função recriada (resto idêntico). Existentes: só perfis AINDA IGUAIS ao modelo da migration anterior.
CREATE OR REPLACE FUNCTION public.fn_criar_perfis_padrao(p_tenant uuid, p_mesmo_com_outros boolean DEFAULT false)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
  v_n integer;
BEGIN
  IF p_tenant IS NULL OR EXISTS (SELECT 1 FROM public.tenants t WHERE t.id = p_tenant AND COALESCE(t.is_template, false)) THEN
    RETURN 0;
  END IF;
  IF NOT p_mesmo_com_outros AND EXISTS (SELECT 1 FROM public.perfis_usuario WHERE tenant_id = p_tenant) THEN
    RETURN 0;
  END IF;

  INSERT INTO public.perfis_usuario (tenant_id, nome, descricao, permissoes)
  SELECT p_tenant, v.nome, v.descricao, v.permissoes FROM (VALUES
   (p_tenant, 'Proprietário', 'Vê e decide tudo, inclusive aprovações; não exclui dados do sistema.',
    '{"bovinocultura":["read","write","delete"],"financeiro":["read","write","approve","delete"],"comercial":["read","write","approve","delete"],"compras":["read","write","approve","delete"],"logistica":["read","write","approve","delete"],"logistica_requisicao":["read","write","create"],"frota":["read","write","delete"],"frota_fretes":["read","write","delete"],"frota_bomba":["read","write","delete"],"mercado":["read","write","delete"],"admin_users":["read","write"],"admin_config":["read","write"],"admin_billing":["read","write"],"admin_audit":["read"]}'::jsonb),
   (p_tenant, 'Gerente da Fazenda', 'Opera todos os módulos da fazenda; financeiro só lança, sem aprovar nem excluir.',
    '{"bovinocultura":["read","write"],"comercial":["read","write","approve"],"compras":["read","write","approve"],"logistica":["read","write","approve"],"logistica_requisicao":["read","write","create"],"frota":["read","write"],"frota_fretes":["read","write"],"frota_bomba":["read","write"],"mercado":["read","write"],"financeiro":["read","write"]}'::jsonb),
   (p_tenant, 'Capataz / Vaqueiro', 'Lança pesagem, manejo e consumo de insumos; não vê financeiro.',
    '{"bovinocultura":["read","write"],"bovinocultura_compras":[],"bovinocultura_romaneios":[],"logistica":["read","write"],"frota":["read","write"],"frota_fretes":[]}'::jsonb),
   (p_tenant, 'Veterinário', 'Lança sanidade, reprodução e manejo; consulta o estoque de medicamentos.',
    '{"bovinocultura":["read","write"],"bovinocultura_compras":[],"bovinocultura_romaneios":[],"logistica":["read"]}'::jsonb),
   (p_tenant, 'Comprador', 'Cotações, pedidos e notas de entrada; consulta estoque.',
    '{"compras":["read","write"],"logistica":["read"]}'::jsonb),
   (p_tenant, 'Financeiro', 'Lança e baixa contas a pagar e a receber; consulta compras e vendas.',
    '{"financeiro":["read","write"],"compras":["read"],"comercial":["read"],"admin_billing":["read","write"]}'::jsonb),
   (p_tenant, 'Contador', 'Somente leitura de financeiro, compras, vendas e estoque (LCDPR e conciliação).',
    '{"financeiro":["read"],"compras":["read"],"comercial":["read"],"logistica":["read"],"admin_audit":["read"]}'::jsonb)
  ) AS v(tenant_id, nome, descricao, permissoes)
  WHERE NOT EXISTS (SELECT 1 FROM public.perfis_usuario x WHERE x.tenant_id = p_tenant AND x.nome = v.nome);
  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END;
$function$;

REVOKE ALL ON FUNCTION public.fn_criar_perfis_padrao(uuid, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_criar_perfis_padrao(uuid, boolean) TO service_role;

UPDATE public.perfis_usuario
   SET permissoes = '{"bovinocultura":["read","write"],"bovinocultura_compras":[],"bovinocultura_romaneios":[],"logistica":["read","write"],"frota":["read","write"],"frota_fretes":[]}'::jsonb
 WHERE nome = 'Capataz / Vaqueiro'
   AND permissoes = '{"bovinocultura":["read","write"],"bovinocultura_compras":[],"bovinocultura_romaneios":[],"logistica":["read","write"],"frota":["read","write"]}'::jsonb;
