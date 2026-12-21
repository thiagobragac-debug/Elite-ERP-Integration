-- LIVE-17 (2026-12-21): o perfil de campo (Capataz / Vaqueiro e Veterinário) tem bovinocultura:read/write no
-- módulo inteiro, e a tela "Compra de animais" e os romaneios herdam isso. Resultado: o Capataz enxerga
-- valores de compra (lotes_compra), contas a pagar das compras e contas a receber dos romaneios.
-- fn_pode_modulo dá prioridade à chave EXATA da tela sobre a do módulo-pai, e lista vazia = sem acesso.
-- Então os dois modelos passam a negar explicitamente bovinocultura_compras e bovinocultura_romaneios.
--  * Clientes novos: fn_criar_perfis_padrao recriada com os dois modelos ajustados (resto idêntico).
--  * Clientes existentes: só os perfis AINDA IGUAIS ao modelo antigo (por nome e permissões exatas)
--    são ajustados; perfil que o cliente personalizou não é tocado.
-- Não altera policies nem funções de permissão.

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
    '{"bovinocultura":["read","write"],"bovinocultura_compras":[],"bovinocultura_romaneios":[],"logistica":["read","write"],"frota":["read","write"]}'::jsonb),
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
   SET permissoes = '{"bovinocultura":["read","write"],"bovinocultura_compras":[],"bovinocultura_romaneios":[],"logistica":["read","write"],"frota":["read","write"]}'::jsonb
 WHERE nome = 'Capataz / Vaqueiro'
   AND permissoes = '{"bovinocultura":["read","write"],"logistica":["read","write"],"frota":["read","write"]}'::jsonb;

UPDATE public.perfis_usuario
   SET permissoes = '{"bovinocultura":["read","write"],"bovinocultura_compras":[],"bovinocultura_romaneios":[],"logistica":["read"]}'::jsonb
 WHERE nome = 'Veterinário'
   AND permissoes = '{"bovinocultura":["read","write"],"logistica":["read"]}'::jsonb;
