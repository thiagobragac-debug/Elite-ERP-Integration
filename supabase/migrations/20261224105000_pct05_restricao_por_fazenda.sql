-- PCT-05 (ADM-01) — "Fazendas permitidas" do usuário passa a valer no servidor.
--
-- Regra: `profiles.fazendas_permitidas` (uuid[]) NULO ou VAZIO = sem restrição. SAAS_ADMIN e ADMIN do cliente
-- também não têm restrição. Lista preenchida = o usuário só enxerga e só grava linhas dessas fazendas
-- (linhas sem fazenda continuam visíveis a todos). Sessão nula (migrations, jobs, service_role) = sem restrição.
--
-- Camadas:
--   1. helpers em auth_helpers (fazendas_do_usuario, pode_fazenda, exige_fazenda, fazenda_efetiva, exige_deposito);
--   2. policy RESTRICTIVE `restricao_fazenda` em toda tabela de `public` com coluna fazenda_id (exceto os cadastros
--      da empresa: produtos, produto_embalagens, protocolo_sanitario_templates) e em `fazendas` (SELECT);
--   3. policy RESTRICTIVE `restricao_fazenda_pai` nas tabelas-filhas (itens de nota, de pedido, romaneio...), que
--      herdam a fazenda do pai;
--   4. gatilho `a00_restricao_fazenda` nas mesmas tabelas: as RPCs SECURITY DEFINER passam por cima do RLS, mas
--      não do gatilho (auth.uid() continua sendo o usuário da requisição).
-- Não mexe em fn_pode_modulo. Idempotente.

-- ═══ 1. Helpers ═══════════════════════════════════════════════════════════════════════════════════════════════

-- NULL = sem restrição. Array (possivelmente vazio) = só essas fazendas.
CREATE OR REPLACE FUNCTION auth_helpers.fazendas_do_usuario() RETURNS uuid[]
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_role  text;
  v_lista uuid[];
BEGIN
  IF v_uid IS NULL THEN RETURN NULL; END IF;                    -- sessão nula: migration, job, service_role
  SELECT upper(p.role::text), p.fazendas_permitidas INTO v_role, v_lista
    FROM profiles p WHERE p.id = v_uid;
  IF NOT FOUND THEN RETURN ARRAY[]::uuid[]; END IF;             -- logado sem perfil: não enxerga fazenda nenhuma
  IF v_role IN ('SAAS_ADMIN', 'ADMIN', 'ADMINISTRADOR') THEN RETURN NULL; END IF;
  IF v_lista IS NULL OR cardinality(v_lista) = 0 THEN RETURN NULL; END IF;
  RETURN v_lista;
END $$;

-- Verdadeiro quando o usuário pode ver/gravar a fazenda (fazenda nula vale para todos).
CREATE OR REPLACE FUNCTION auth_helpers.pode_fazenda(p_fazenda uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
  SELECT p_fazenda IS NULL
      OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
      OR p_fazenda = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[])
$$;

-- Recusa (42501) quando o usuário não pode a fazenda.
CREATE OR REPLACE FUNCTION auth_helpers.exige_fazenda(p_fazenda uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
BEGIN
  IF NOT auth_helpers.pode_fazenda(p_fazenda) THEN
    RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
  END IF;
END $$;

-- Para RPCs de leitura/gravação que recebem a fazenda por parâmetro. Sem restrição: devolve o parâmetro.
-- Restrito: fazenda fora da lista = erro; fazenda nula = a única fazenda permitida (com 2+, o usuário tem de escolher).
CREATE OR REPLACE FUNCTION auth_helpers.fazenda_efetiva(p_fazenda uuid) RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_lista uuid[] := auth_helpers.fazendas_do_usuario();
BEGIN
  IF v_lista IS NULL THEN RETURN p_fazenda; END IF;
  IF p_fazenda IS NULL THEN
    IF cardinality(v_lista) = 1 THEN RETURN v_lista[1]; END IF;
    RAISE EXCEPTION 'FAZENDA_NAO_INFORMADA: escolha a fazenda; seu acesso não inclui a visão de todas juntas.' USING ERRCODE = '42501';
  END IF;
  IF p_fazenda = ANY (v_lista) THEN RETURN p_fazenda; END IF;
  RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
END $$;

-- Para RPCs que recebem o depósito: vale a fazenda do depósito. Restrito sem depósito informado = erro.
CREATE OR REPLACE FUNCTION auth_helpers.exige_deposito(p_deposito uuid) RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_fazenda uuid;
BEGIN
  IF (SELECT auth_helpers.fazendas_do_usuario()) IS NULL THEN RETURN; END IF;
  IF p_deposito IS NULL THEN
    RAISE EXCEPTION 'FAZENDA_NAO_INFORMADA: escolha o depósito; seu acesso é restrito a algumas fazendas.' USING ERRCODE = '42501';
  END IF;
  SELECT d.fazenda_id INTO v_fazenda FROM depositos d WHERE d.id = p_deposito;
  PERFORM auth_helpers.exige_fazenda(v_fazenda);
END $$;

REVOKE ALL ON FUNCTION auth_helpers.fazendas_do_usuario() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION auth_helpers.pode_fazenda(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION auth_helpers.exige_fazenda(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION auth_helpers.fazenda_efetiva(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION auth_helpers.exige_deposito(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION auth_helpers.fazendas_do_usuario() TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth_helpers.pode_fazenda(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth_helpers.exige_fazenda(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth_helpers.fazenda_efetiva(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION auth_helpers.exige_deposito(uuid) TO authenticated, service_role;

-- Gatilho de gravação: vale também para quem escreve por função SECURITY DEFINER.
CREATE OR REPLACE FUNCTION public.fn_restricao_fazenda_gatilho() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
DECLARE v_lista uuid[];
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
  END IF;
  v_lista := auth_helpers.fazendas_do_usuario();
  IF v_lista IS NOT NULL THEN
    IF TG_OP IN ('INSERT', 'UPDATE') AND NEW.fazenda_id IS NOT NULL AND NOT (NEW.fazenda_id = ANY (v_lista)) THEN
      RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;
    IF TG_OP IN ('UPDATE', 'DELETE') AND OLD.fazenda_id IS NOT NULL AND NOT (OLD.fazenda_id = ANY (v_lista)) THEN
      RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: seu acesso não inclui esta fazenda.' USING ERRCODE = '42501';
    END IF;
  END IF;
  RETURN CASE WHEN TG_OP = 'DELETE' THEN OLD ELSE NEW END;
END $$;
REVOKE ALL ON FUNCTION public.fn_restricao_fazenda_gatilho() FROM PUBLIC, anon;

-- ═══ 2 e 4. Policy RESTRICTIVE + gatilho nas tabelas com fazenda_id ═══════════════════════════════════════════
DO $$
DECLARE
  v_rel record;
  v_expr constant text :=
    'fazenda_id IS NULL OR (SELECT auth_helpers.fazendas_do_usuario()) IS NULL'
    || ' OR fazenda_id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[])';
BEGIN
  FOR v_rel IN
    SELECT c.relname::text AS nome
      FROM pg_class c
      JOIN pg_namespace n ON n.oid = c.relnamespace
      JOIN pg_attribute a ON a.attrelid = c.oid AND a.attname = 'fazenda_id' AND NOT a.attisdropped
     WHERE n.nspname = 'public'
       AND c.relkind IN ('r', 'p')
       AND c.relname NOT LIKE 'saas\_%'
       AND c.relname NOT IN ('produtos', 'produto_embalagens', 'protocolo_sanitario_templates')
     ORDER BY c.relname
  LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', v_rel.nome);
    EXECUTE format('DROP POLICY IF EXISTS restricao_fazenda ON public.%I', v_rel.nome);
    EXECUTE format(
      'CREATE POLICY restricao_fazenda ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
      v_rel.nome, v_expr, v_expr);
    EXECUTE format('DROP TRIGGER IF EXISTS a00_restricao_fazenda ON public.%I', v_rel.nome);
    EXECUTE format(
      'CREATE TRIGGER a00_restricao_fazenda BEFORE INSERT OR UPDATE OR DELETE ON public.%I'
      || ' FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_fazenda_gatilho()', v_rel.nome);
  END LOOP;
END $$;

-- A lista de fazendas do seletor: o usuário restrito só vê as dele.
DROP POLICY IF EXISTS restricao_fazenda ON public.fazendas;
CREATE POLICY restricao_fazenda ON public.fazendas AS RESTRICTIVE FOR SELECT TO authenticated
  USING ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL
         OR id = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]));

-- ═══ 3. Tabelas-filhas (sem fazenda_id): herdam a fazenda do pai ══════════════════════════════════════════════
DO $$
DECLARE
  v_par record;
BEGIN
  FOR v_par IN
    SELECT * FROM (VALUES
      ('notas_entrada_itens', 'nota_id', 'notas_entrada'),
      ('notas_saida_itens', 'nota_id', 'notas_saida'),
      ('notas_saida_eventos', 'nota_id', 'notas_saida'),
      ('pedidos_venda_itens', 'pedido_id', 'pedidos_venda'),
      ('romaneios_animais', 'romaneio_id', 'romaneios'),
      ('romaneio_historico', 'romaneio_id', 'romaneios'),
      ('auditoria_itens', 'auditoria_id', 'auditorias_estoque'),
      ('contratos_barter', 'contrato_id', 'contratos'),
      ('contratos_cronograma', 'contrato_id', 'contratos'),
      ('contratos_fixacoes', 'contrato_id', 'contratos'),
      ('contratos_hedge', 'contrato_id', 'contratos'),
      ('frota_documentos', 'maquina_id', 'maquinas'),
      ('frota_pneus', 'maquina_id', 'maquinas'),
      ('reforma_etapas', 'maquina_id', 'maquinas'),
      ('titulos_rateio_lotes', 'lote_id', 'lotes')
    ) AS t(filho, coluna, pai)
  LOOP
    IF to_regclass('public.' || v_par.filho) IS NULL OR to_regclass('public.' || v_par.pai) IS NULL THEN
      CONTINUE;
    END IF;
    EXECUTE format('DROP POLICY IF EXISTS restricao_fazenda_pai ON public.%I', v_par.filho);
    -- o EXISTS lê o pai com o RLS do usuário: a policy restricao_fazenda do pai decide
    EXECUTE format(
      'CREATE POLICY restricao_fazenda_pai ON public.%I AS RESTRICTIVE FOR ALL TO authenticated'
      || ' USING ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL OR %I IS NULL'
      || '        OR EXISTS (SELECT 1 FROM public.%I p WHERE p.id = %I.%I))'
      || ' WITH CHECK ((SELECT auth_helpers.fazendas_do_usuario()) IS NULL OR %I IS NULL'
      || '        OR EXISTS (SELECT 1 FROM public.%I p WHERE p.id = %I.%I))',
      v_par.filho, v_par.coluna, v_par.pai, v_par.filho, v_par.coluna,
      v_par.coluna, v_par.pai, v_par.filho, v_par.coluna);
  END LOOP;
END $$;

-- ═══ 5. Estoque: quem manda é a fazenda do DEPÓSITO ═══════════════════════════════════════════════════════════
-- `saldos_estoque` e `saldos_por_lote` guardam fazenda_id nulo (a fazenda está no depósito) e 6 movimentações
-- têm fazenda diferente da do depósito: só a coluna fazenda_id deixaria o saldo da outra fazenda legível.
-- Política extra: a linha só é visível/gravável se o depósito é visível (depositos já tem a restrição por fazenda).
DO $$
DECLARE
  v_tab text;
  v_expr constant text :=
    '(SELECT auth_helpers.fazendas_do_usuario()) IS NULL OR deposito_id IS NULL'
    || ' OR EXISTS (SELECT 1 FROM public.depositos d WHERE d.id = deposito_id)';
BEGIN
  FOREACH v_tab IN ARRAY ARRAY['saldos_estoque', 'saldos_por_lote', 'movimentacoes_estoque',
                               'notas_entrada_itens', 'notas_saida_itens', 'nota_fiscal_itens']
  LOOP
    IF to_regclass('public.' || v_tab) IS NULL THEN CONTINUE; END IF;
    EXECUTE format('DROP POLICY IF EXISTS restricao_fazenda_deposito ON public.%I', v_tab);
    EXECUTE format(
      'CREATE POLICY restricao_fazenda_deposito ON public.%I AS RESTRICTIVE FOR ALL TO authenticated USING (%s) WITH CHECK (%s)',
      v_tab, v_expr, v_expr);
  END LOOP;
END $$;

-- Gatilho: a movimentação só é gravada em depósito de fazenda permitida (vale para as RPCs DEFINER).
CREATE OR REPLACE FUNCTION public.fn_restricao_deposito_gatilho() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND (SELECT auth_helpers.fazendas_do_usuario()) IS NOT NULL THEN
    IF NEW.deposito_id IS NOT NULL THEN
      PERFORM auth_helpers.exige_fazenda((SELECT d.fazenda_id FROM public.depositos d WHERE d.id = NEW.deposito_id));
    END IF;
  END IF;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.fn_restricao_deposito_gatilho() FROM PUBLIC, anon;

DROP TRIGGER IF EXISTS a01_restricao_deposito ON public.movimentacoes_estoque;
CREATE TRIGGER a01_restricao_deposito BEFORE INSERT OR UPDATE OF deposito_id ON public.movimentacoes_estoque
  FOR EACH ROW EXECUTE FUNCTION public.fn_restricao_deposito_gatilho();
