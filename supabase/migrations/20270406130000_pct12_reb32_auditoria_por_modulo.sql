-- PCT-12 / REB-32: o registro de auditoria guarda a linha inteira, antes e depois, de animais, pesagens, contas, contas
-- bancárias, contratos... e qualquer login da empresa lia tudo. Era um atalho por cima das etapas 1, 2 e 3 e do PCT-04.
-- Agora lê:
--   * tudo: quem tem Administração (o módulo ou alguma tela dele), além do administrador;
--   * o que a própria pessoa fez (Minha conta > Segurança);
--   * os registros das tabelas dos módulos que a pessoa já pode ler (histórico do pasto, histórico do pedido de venda,
--     relatório Log de Auditoria para o Financeiro).
-- Tabela que não está na lista só aparece para Administração: tabela nova nasce fechada.
-- Só leitura: gravar auditoria continua igual. Pode rodar de novo. Para voltar: DROP POLICY leitura_auditoria ON public.audit_logs.

CREATE OR REPLACE FUNCTION public.fn_auditoria_entidades_visiveis()
 RETURNS text[]
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT COALESCE(array_agg(DISTINCT e), '{}')
    FROM (VALUES
      ('bovinocultura', 'animais,animal,lotes,lote,pastos,pasto,pesagens,sanidade,eventos_reprodutivos,confinamento,dietas,tratos,leituras_cocho,romaneios,periodos_rebanho'),
      ('financeiro', 'contas_pagar,contas_receber,contas_bancarias,financiamentos,adiantamentos,adiantamentos_compensacoes,periodos_contabeis,tenant_config_fiscal,categorias_sistema,notas_entrada,notas_saida'),
      ('comercial', 'pedidos_venda,notas_saida,contratos,contratos_barter,contratos_cronograma,contratos_fixacoes,contratos_hedge,parceiros,romaneios'),
      ('compras', 'pedidos_compra,notas_entrada,parceiros'),
      ('logistica', 'produtos,movimentacoes_estoque'),
      ('frota', 'maquinas,manutencao_frota,manutencao_planos,abastecimentos,frota_apontamentos,frota_bomba_fechamentos,frota_checklist_modelos,frota_checklists,frota_documentos,frota_fretes,frota_liberacoes,frota_lubrificantes,frota_ocorrencias,frota_operacoes_planejadas,frota_operadores,frota_pneu_eventos,frota_pneus,frota_recebimentos_diesel'),
      ('mercado', 'mercado_precos_manuais,hedge_posicoes,hedge_ajustes')
    ) m(modulo, entidades)
    CROSS JOIN LATERAL unnest(string_to_array(m.entidades, ',')) e
   WHERE public.fn_pode_ler_modulo_ou_tela(m.modulo);
$function$;
REVOKE ALL ON FUNCTION public.fn_auditoria_entidades_visiveis() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_auditoria_entidades_visiveis() TO authenticated, service_role;

SELECT set_config('lock_timeout', '5s', true);  -- vale dentro de BEGIN/COMMIT
DROP POLICY IF EXISTS leitura_auditoria ON public.audit_logs;
CREATE POLICY leitura_auditoria ON public.audit_logs AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT public.fn_pode_ler_modulo_ou_tela('admin'))
      OR user_id = (SELECT auth.uid())
      OR lower(COALESCE(entity, table_name)) = ANY ((SELECT public.fn_auditoria_entidades_visiveis())::text[]));
