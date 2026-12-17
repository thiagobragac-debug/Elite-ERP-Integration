-- PCT-30 / SAAS-15 (3): todo cliente novo nasce com os perfis de acesso prontos, sem depender do
-- tenant modelo (que hoje não tem perfil nenhum, então nada é clonado e 14 dos 16 clientes não
-- têm perfil algum).
--  * fn_criar_perfis_padrao(tenant, p_mesmo_com_outros): se o tenant não tem nenhum perfil (ou, no
--    gatilho, mesmo com perfis vindos do clone do modelo), cria os que faltam por nome: Proprietário, Gerente
--    da Fazenda, Capataz/Vaqueiro, Veterinário, Comprador, Financeiro e Contador, com as mesmas
--    permissões dos modelos da tela de perfis (ProfileForm.applyTemplate). Idempotente.
--    ACHADO: há DOIS tenants com is_template (o 'TEMPLATE MASTER', sem perfil, e o tenant QA, com 3
--    perfis 'QA Compras ...'); o clone pega LIMIT 1 e hoje todo cliente novo recebe os 3 perfis de QA.
--    Esta migration NÃO mexe nisso (decisão do dono: desmarcar is_template do tenant QA).
--  * gatilho AFTER INSERT em tenants (depois do clone do modelo: se o modelo trouxe perfis, não
--    cria nada) — assim register_new_tenant e create_initial_tenant_and_farm não precisam mudar.
--  * ajuste dos clientes que já existem sem perfil.
-- Não mexe em função existente; só cria função e gatilho novos.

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
    '{"bovinocultura":["read","write"],"logistica":["read","write"],"frota":["read","write"]}'::jsonb),
   (p_tenant, 'Veterinário', 'Lança sanidade, reprodução e manejo; consulta o estoque de medicamentos.',
    '{"bovinocultura":["read","write"],"logistica":["read"]}'::jsonb),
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
DROP FUNCTION IF EXISTS public.fn_criar_perfis_padrao(uuid);
REVOKE ALL ON FUNCTION public.fn_criar_perfis_padrao(uuid, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.fn_criar_perfis_padrao(uuid, boolean) TO service_role;

CREATE OR REPLACE FUNCTION public.trg_tenants_perfis_padrao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
  PERFORM public.fn_criar_perfis_padrao(NEW.id, true);
  RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.trg_tenants_perfis_padrao() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_tenants_perfis_padrao ON public.tenants;
CREATE TRIGGER trg_tenants_perfis_padrao
AFTER INSERT ON public.tenants
FOR EACH ROW EXECUTE FUNCTION public.trg_tenants_perfis_padrao();

-- clientes que já existem sem nenhum perfil
SELECT public.fn_criar_perfis_padrao(t.id)
  FROM public.tenants t
 WHERE NOT COALESCE(t.is_template, false)
   AND NOT EXISTS (SELECT 1 FROM public.perfis_usuario p WHERE p.tenant_id = t.id);
