-- PCT-12 / REB-32, etapa 3: as demais tabelas do rebanho deixam de ser lidas por qualquer login da empresa.
-- Mesma regra das etapas 1 e 2 (20270406100000 e 20270406110000): política RESTRICTIVE só de SELECT, somada às de empresa,
-- fazenda (PCT-05) e sessão de suporte (PCT-03b), que não mudam. Administrador, jobs, service_role e SECURITY DEFINER não mudam.
-- Inventário completo, por tabela e por tela: docs/revisao/auditoria-2026-12-08/reb32-inventario-leitura.md
-- Por que cada módulo além de Pecuária:
--   lotes ............ financeiro (rateio e lançamento), frota (apontamento e frete), mercado (equilíbrio e alerta),
--                      logistica (saída de insumo para lote), admin (edição pela auditoria)
--   pastos ........... frota (apontamento), logistica (saída para pasto), admin
--   historico_movimentacao_animal . financeiro e frota (visões de CPV e frete rodam com a permissão do usuário)
--   romaneios ........ comercial (nota e painel de vendas), financeiro (margem), frota (frete ligado ao romaneio)
--   romaneios_animais  comercial e financeiro (margem do romaneio)
--   lotes_compra ..... financeiro e frota (CPV, frete); compras e comercial: a exclusão de parceiro conta as compras de gado.
--                      Sem ler, a contagem dá 0, o parceiro é excluído e a compra perde o fornecedor (FK ON DELETE SET NULL).
--   receitas_veterinarias . logistica e frota (carrinho de saída de insumo com receita)
--   periodos_rebanho . admin (fechamento do rebanho em Configurações)
-- Ficaram de fora: reforma_parametros (é reforma tributária, não pasto) e sanidade_doencas (catálogo público de doenças).
-- Pode rodar de novo. Para voltar: DROP POLICY leitura_rebanho ON public.<tabela>.

DO $$
DECLARE
  r record;
  v_regra text;
  v_n int := 0;
BEGIN
  -- criar política trava a tabela por um instante: se alguém estiver usando, desiste em 5 s em vez de enfileirar o sistema
  PERFORM set_config('lock_timeout', '5s', true);
  FOR r IN SELECT * FROM (VALUES
      -- nutrição
      ('tratos', ''), ('custos_animal', ''), ('leituras_cocho', ''), ('nutricao_estornos', ''), ('dietas', ''), ('dietas_versoes', ''),
      -- sanidade
      ('sanidade', ''), ('sanidade_animais', ''), ('sanidade_casos', ''), ('calendario_sanitario', ''), ('responsaveis_tecnicos', ''),
      ('protocolo_sanitario_templates', ''), ('protocolo_sanitario_etapas', ''), ('receitas_veterinarias', 'logistica,frota'),
      -- reprodução
      ('estacoes_monta', ''), ('estacao_monta_matrizes', ''), ('estacao_monta_touros', ''), ('exames_andrologicos', ''), ('protocolos', ''),
      ('protocolos_reprodutivos', ''), ('protocolo_animais', ''), ('protocolo_etapas', ''), ('protocolo_templates', ''),
      ('protocolo_template_etapas', ''), ('protocolo_template_revisoes', ''),
      -- lotes, pastos e confinamento
      ('lotes', 'financeiro,frota,mercado,logistica,admin'), ('pastos', 'frota,logistica,admin'), ('confinamento', ''),
      ('pasto_movimentacoes', ''), ('pasto_manejos', ''), ('reformas_pasto', ''), ('reforma_etapas', ''),
      ('historico_movimentacao_animal', 'financeiro,frota'), ('periodos_rebanho', 'admin'),
      -- compra e venda de gado
      ('lotes_compra', 'compras,comercial,financeiro,frota'), ('romaneios', 'comercial,financeiro,frota'),
      ('romaneios_animais', 'comercial,financeiro'), ('romaneio_historico', ''), ('romaneio_acerto_ajustes', ''), ('romaneio_acerto_categorias', '')
    ) AS t(tabela, outros)
  LOOP
    IF NOT (SELECT c.relrowsecurity FROM pg_class c WHERE c.oid = format('public.%I', r.tabela)::regclass) THEN
      RAISE EXCEPTION 'REB-32: % está sem RLS; a política não teria efeito.', r.tabela;
    END IF;
    SELECT string_agg(format('public.fn_pode_ler_modulo_ou_tela(%L)', m), ' OR ' ORDER BY o) INTO v_regra
      FROM unnest(array_remove(string_to_array('bovinocultura,' || r.outros, ','), '')) WITH ORDINALITY u(m, o);
    EXECUTE format('DROP POLICY IF EXISTS leitura_rebanho ON public.%I', r.tabela);
    EXECUTE format('CREATE POLICY leitura_rebanho ON public.%I AS RESTRICTIVE FOR SELECT TO authenticated USING ((SELECT %s))', r.tabela, v_regra);
    v_n := v_n + 1;
  END LOOP;
  RAISE NOTICE 'REB-32 etapa 3: % tabelas', v_n;
END $$;
