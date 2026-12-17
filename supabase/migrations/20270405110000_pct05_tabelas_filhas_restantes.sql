-- PCT-05 (4ª rodada, 16/12/2026): tabelas-filhas sem fazenda_id que ficaram de fora da 20261224105000 e deixavam o usuário
-- restrito a fazendas LER (e gravar) linhas ligadas à fazenda de outro. Levantamento no banco vivo: tabelas do schema public sem
-- policy restricao_fazenda*, que têm FK para uma tabela já restrita por fazenda (contas_bancarias, depositos, maquinas, romaneios, ...).
-- O caso que aparecia na tela: movimentos_bancarios (extrato do painel financeiro lido direto da tabela, de todas as contas do cliente).
--
-- Mesmo desenho do item 3 da 20261224105000: policy RESTRICTIVE restricao_fazenda_pai_<coluna>; a linha só é visível/gravável se
-- a coluna é nula, se o usuário não tem restrição ou se a fazenda do registro-pai é permitida.
-- O registro-pai é lido com o RLS do usuário (a policy restricao_fazenda do pai decide), exceto depósito: usa
-- auth_helpers.pode_deposito (SECURITY DEFINER), porque o operador de frota pode não ter o módulo de logística e não enxergaria a tabela depositos.
--   movimentos_bancarios, extrato_linhas, extrato_saldos   -> conta bancária (movimentos_bancarios também pelo financiamento)
--   (transferencias_estoque já tem a restrição por fazenda embutida na policy de leitura: não entra aqui)
--   frota_comboios, frota_recebimentos_diesel               -> depósito (frota_comboios também pela máquina)
--   frota_lubrificantes, frota_ocorrencias, frota_pneu_eventos -> máquina
--   adiantamentos_compensacoes -> adiantamento; hedge_ajustes -> posição de hedge; market_alerts -> lote
--   protocolo_etapas -> protocolo reprodutivo (movimentacoes_lote_detalhe ficou de fora: sem policy permissiva, já nega a leitura direta)
--   romaneio_acerto_ajustes, romaneio_acerto_categorias    -> romaneio
-- Sem restrição (ADMIN, lista vazia, sessão nula/job): nada muda. Idempotente. Depende de 20261224105000_pct05_restricao_por_fazenda.sql.

CREATE OR REPLACE FUNCTION auth_helpers.pode_deposito(p_deposito uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
  SELECT p_deposito IS NULL
      OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
      OR auth_helpers.pode_fazenda((SELECT d.fazenda_id FROM public.depositos d WHERE d.id = p_deposito))
$$;
REVOKE ALL ON FUNCTION auth_helpers.pode_deposito(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION auth_helpers.pode_deposito(uuid) TO authenticated, service_role;

DO $$
DECLARE
  v_par record;
  v_expr text;
  v_n int := 0;
BEGIN
  FOR v_par IN
    SELECT * FROM (VALUES
      ('movimentos_bancarios',          'conta_bancaria_id',     'contas_bancarias'),
      ('movimentos_bancarios',          'financiamento_id',      'financiamentos'),
      ('extrato_linhas',                'conta_bancaria_id',     'contas_bancarias'),
      ('extrato_saldos',                'conta_bancaria_id',     'contas_bancarias'),
      ('frota_comboios',                'deposito_id',           'depositos'),
      ('frota_comboios',                'maquina_id',            'maquinas'),
      ('frota_recebimentos_diesel',     'deposito_id',           'depositos'),
      ('frota_lubrificantes',           'maquina_id',            'maquinas'),
      ('frota_ocorrencias',             'maquina_id',            'maquinas'),
      ('frota_pneu_eventos',            'maquina_id',            'maquinas'),
      ('adiantamentos_compensacoes',    'adiantamento_id',       'adiantamentos'),
      ('hedge_ajustes',                 'posicao_id',            'hedge_posicoes'),
      ('market_alerts',                 'lote_id',               'lotes'),
      ('protocolo_etapas',              'protocolo_id',          'protocolos_reprodutivos'),
      ('romaneio_acerto_ajustes',       'romaneio_id',           'romaneios'),
      ('romaneio_acerto_categorias',    'romaneio_id',           'romaneios')
    ) AS t(filho, coluna, pai)
  LOOP
    IF to_regclass('public.' || v_par.filho) IS NULL OR to_regclass('public.' || v_par.pai) IS NULL THEN
      CONTINUE;
    END IF;
    IF NOT EXISTS (SELECT 1 FROM information_schema.columns c
                    WHERE c.table_schema = 'public' AND c.table_name = v_par.filho AND c.column_name = v_par.coluna) THEN
      CONTINUE;
    END IF;
    IF v_par.pai = 'depositos' THEN
      v_expr := format('(SELECT auth_helpers.fazendas_do_usuario()) IS NULL OR %I IS NULL OR auth_helpers.pode_deposito(%I)',
                       v_par.coluna, v_par.coluna);
    ELSE
      v_expr := format('(SELECT auth_helpers.fazendas_do_usuario()) IS NULL OR %1$I IS NULL'
                       || ' OR EXISTS (SELECT 1 FROM public.%2$I p WHERE p.id = %3$I.%1$I)',
                       v_par.coluna, v_par.pai, v_par.filho);
    END IF;
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_par.filho);
    EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', 'restricao_fazenda_pai_' || v_par.coluna, v_par.filho);
    EXECUTE format('CREATE POLICY %I ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
                   'restricao_fazenda_pai_' || v_par.coluna, v_par.filho, v_expr, v_expr);
    v_n := v_n + 1;
  END LOOP;
  RAISE NOTICE 'PCT-05 (tabelas-filhas restantes): % policies criadas/atualizadas', v_n;
END $$;
