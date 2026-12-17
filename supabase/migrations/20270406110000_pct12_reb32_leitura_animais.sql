-- PCT-12 / REB-32, etapa 2: a tabela animais só é lida por quem usa o rebanho em algum módulo.
-- Depende da etapa 1 (20270406100000), já aplicada em pesagens, nutricao_animais e eventos_reprodutivos.
-- Quem continua lendo, e por quê:
--   bovinocultura .. o módulo (ou qualquer tela dele)
--   financeiro ..... valor do rebanho no painel, custo e margem
--   comercial ...... venda de gado: margem do romaneio na nota de saída (que também exige Financeiro) roda com a permissão do usuário
--   frota .......... CPV e frete por animal (visões que rodam com a permissão do usuário)
--   mercado ........ lista de lotes do ponto de equilíbrio e do alerta de preço
--   logistica ...... escolher o animal de destino na saída de insumo do Estoque
--   admin .......... contagem de animais da Assinatura e busca por brinco na auditoria (sem isto mostrariam zero, sem erro)
-- Quem deixa de ler: perfil que só tem Compras, ou sem nenhum módulo. Excluir fornecedor não lê animais.
-- Como na etapa 1: política RESTRICTIVE só de SELECT, somada às de empresa, fazenda e suporte. Administrador, jobs,
-- service_role e funções SECURITY DEFINER não mudam. Cenário: supabase/tests/cenario_pct12_reb32_animais.sql.
-- Pode rodar de novo. Para voltar: DROP POLICY leitura_rebanho ON public.animais.

DO $$
BEGIN
  IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = 'public.animais'::regclass) THEN
    RAISE EXCEPTION 'REB-32: animais está sem RLS; a política não teria efeito.';
  END IF;
  DROP POLICY IF EXISTS leitura_rebanho ON public.animais;
  -- um só (SELECT ...) com tudo dentro: avaliado uma vez por consulta, não por linha
  CREATE POLICY leitura_rebanho ON public.animais AS RESTRICTIVE FOR SELECT TO authenticated
    USING ((SELECT public.fn_pode_ler_modulo_ou_tela('bovinocultura')
                OR public.fn_pode_ler_modulo_ou_tela('financeiro')
                OR public.fn_pode_ler_modulo_ou_tela('comercial')
                OR public.fn_pode_ler_modulo_ou_tela('frota')
                OR public.fn_pode_ler_modulo_ou_tela('mercado')
                OR public.fn_pode_ler_modulo_ou_tela('logistica')
                OR public.fn_pode_ler_modulo_ou_tela('admin')));
END $$;
