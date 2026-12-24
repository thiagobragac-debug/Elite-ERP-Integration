-- Lote 14: o que um funcionário com acesso limitado alcançava pela API (exploração de 24/12/2026).
do $guarda$
declare r record;
begin
  for r in select * from (values
    ('public.admin_atualizar_membro(uuid,uuid,uuid,uuid[],text)', '989afd72f7e318374a3b82c9fe60a7b6'),
    ('public.trg_perfil_nao_concede_alem()', '9ecee50bf38776203294ef85bd12e42c'),
    ('public.fn_pode_ler_modulo_ou_tela(text)', '03374d743b0d5d8dddd3447e9c7619a4'),
    ('public.fn_pode_acao_modulo_ou_tela(text,text)', '9bc68e3abdf6d209097b6d77ae2407ce'),
    ('public.api_key_criar(text,text[])', 'd973f8d67d9330bc47817a8f1712e6c6'),
    ('public.fn_pedido_compra_alcada()', '2175d7503cae7384d0a8d51fe6b6b791'),
    ('public.fn_pedido_compra_enfileira()', 'a6e2028db8c8d32f7385b84e06b97c83'),
    ('public.trg_inherit_animal_especie_aptidao()', '276a0aac349ae2f66ac41aba712432ca'),
    ('auth_helpers.get_auth_tenant()', 'a094ab7987521c8144d3566a2b445831')
  ) x(f, m) loop
    if md5(pg_get_functiondef(r.f::regprocedure)) <> r.m then
      raise exception '% mudou desde a leitura; releia a definição viva e refaça a migration', r.f;
    end if;
  end loop;
end
$guarda$;

-- 1. Quem administra usuários sem ser administrador só concede perfil e fazendas que também tem.
CREATE OR REPLACE FUNCTION public.fn_fazendas_dentro_das_minhas(p_novas uuid[])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT m.lista IS NULL OR (cardinality(coalesce(p_novas, '{}')) > 0 AND p_novas <@ m.lista)
    FROM (SELECT auth_helpers.fazendas_do_usuario() AS lista) m;
$function$;
REVOKE ALL ON FUNCTION public.fn_fazendas_dentro_das_minhas(uuid[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_fazendas_dentro_das_minhas(uuid[]) TO authenticated, service_role;

CREATE OR REPLACE FUNCTION public.admin_atualizar_membro(p_user_id uuid, p_perfil_id uuid, p_cargo_id uuid, p_fazendas uuid[], p_role text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
  v_tenant uuid := auth_helpers.get_tenant_efetivo();
  v_m public.tenant_membros%ROWTYPE;
  v_chamador_admin boolean;
  v_novo text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão inválida.' USING ERRCODE = '42501';
  END IF;
  IF NOT public.fn_pode_modulo('admin_users', 'write') THEN
    RAISE EXCEPTION 'Sem permissão para alterar usuários.' USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_m FROM public.tenant_membros WHERE user_id = p_user_id AND tenant_id = v_tenant;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Usuário não encontrado nesta organização.' USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = auth.uid()
                  AND upper(p.role::text) IN ('ADMIN', 'ADMINISTRADOR', 'SAAS_ADMIN'))
    INTO v_chamador_admin;

  v_novo := v_m.role;
  IF p_role IS NOT NULL AND btrim(p_role) <> '' THEN
    IF upper(btrim(p_role)) NOT IN ('ADMIN', 'USER') THEN
      RAISE EXCEPTION 'Tipo de acesso inválido.' USING ERRCODE = '22023';
    END IF;
    -- Não reescreve 'ADMINISTRADOR'/'user' legados quando o tipo não muda.
    IF (upper(btrim(p_role)) = 'ADMIN') <> (upper(v_m.role) IN ('ADMIN', 'ADMINISTRADOR')) THEN
      v_novo := upper(btrim(p_role));
    END IF;
  END IF;

  IF p_user_id = auth.uid() AND (
       v_novo IS DISTINCT FROM v_m.role OR p_perfil_id IS DISTINCT FROM v_m.perfil_id
       OR p_cargo_id IS DISTINCT FROM v_m.cargo_id OR p_fazendas IS DISTINCT FROM v_m.fazendas_permitidas) THEN
    RAISE EXCEPTION 'Você não pode alterar o próprio tipo de acesso, perfil, cargo ou fazendas permitidas.' USING ERRCODE = '42501';
  END IF;

  IF v_novo IS DISTINCT FROM v_m.role AND NOT v_chamador_admin THEN
    RAISE EXCEPTION 'Apenas um administrador pode mudar o tipo de acesso de alguém.' USING ERRCODE = '42501';
  END IF;
  IF upper(v_m.role) IN ('ADMIN', 'ADMINISTRADOR') AND upper(v_novo) NOT IN ('ADMIN', 'ADMINISTRADOR')
     AND v_m.ativo AND NOT public.fn_outro_admin_ativo(v_tenant, p_user_id) THEN
    RAISE EXCEPTION 'Esta é a única pessoa administradora ativa da conta. Torne outra pessoa administradora antes de mudar este acesso.' USING ERRCODE = 'P0001';
  END IF;

  IF p_perfil_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.perfis_usuario WHERE id = p_perfil_id AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Perfil de acesso inválido.' USING ERRCODE = '22023';
  END IF;
  IF p_cargo_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM public.cargos WHERE id = p_cargo_id AND tenant_id = v_tenant) THEN
    RAISE EXCEPTION 'Cargo inválido.' USING ERRCODE = '22023';
  END IF;
  IF coalesce(array_length(p_fazendas, 1), 0) > 0 AND
     (SELECT count(*) FROM public.fazendas WHERE tenant_id = v_tenant AND id = ANY (p_fazendas))
       <> (SELECT count(DISTINCT x) FROM unnest(p_fazendas) x) THEN
    RAISE EXCEPTION 'Fazenda inválida.' USING ERRCODE = '22023';
  END IF;

  IF p_perfil_id IS NOT NULL AND p_perfil_id IS DISTINCT FROM v_m.perfil_id
     AND NOT public.fn_permissoes_dentro_das_minhas((SELECT u.permissoes FROM public.perfis_usuario u WHERE u.id = p_perfil_id)) THEN
    RAISE EXCEPTION 'Você não pode atribuir um perfil com permissões que você mesmo não tem.' USING ERRCODE = '42501';
  END IF;
  IF p_fazendas IS DISTINCT FROM v_m.fazendas_permitidas AND NOT public.fn_fazendas_dentro_das_minhas(p_fazendas) THEN
    RAISE EXCEPTION 'Você só pode dar acesso às fazendas que você também acessa.' USING ERRCODE = '42501';
  END IF;

  PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'acesso_de_usuario_alterado', jsonb_build_object('user_id', p_user_id, 'role', v_novo, 'perfil_id', p_perfil_id, 'cargo_id', p_cargo_id));

  UPDATE public.tenant_membros
     SET role = v_novo, perfil_id = p_perfil_id, cargo_id = p_cargo_id, fazendas_permitidas = p_fazendas
   WHERE user_id = p_user_id AND tenant_id = v_tenant;
END;
$function$;

CREATE OR REPLACE FUNCTION public.trg_perfil_nao_concede_alem()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public', 'pg_temp'
AS $function$
BEGIN
    IF current_user IN ('authenticated', 'anon') THEN
        IF TG_TABLE_NAME = 'perfis_usuario' THEN
            IF NOT public.fn_permissoes_dentro_das_minhas(NEW.permissoes, CASE WHEN TG_OP = 'UPDATE' THEN OLD.permissoes END) THEN
                RAISE EXCEPTION 'Você não pode conceder uma permissão que você mesmo não tem.' USING ERRCODE = '42501';
            END IF;
        ELSIF NEW.perfil_id IS NOT NULL AND (TG_OP = 'INSERT' OR NEW.perfil_id IS DISTINCT FROM OLD.perfil_id) THEN
            IF NOT public.fn_permissoes_dentro_das_minhas((SELECT u.permissoes FROM public.perfis_usuario u WHERE u.id = NEW.perfil_id)) THEN
                RAISE EXCEPTION 'Você não pode atribuir um perfil com permissões que você mesmo não tem.' USING ERRCODE = '42501';
            END IF;
        END IF;
        IF TG_TABLE_NAME = 'profiles' THEN
            IF (TG_OP = 'INSERT' OR NEW.fazendas_permitidas IS DISTINCT FROM OLD.fazendas_permitidas) AND NOT public.fn_fazendas_dentro_das_minhas(NEW.fazendas_permitidas) THEN
                RAISE EXCEPTION 'Você só pode dar acesso às fazendas que você também acessa.' USING ERRCODE = '42501';
            END IF;
        END IF;
    END IF;
    RETURN NEW;
END $function$;

-- 2. Vínculo inativado não abre a empresa, ainda que o cadastro da pessoa continue apontando para ela.
CREATE OR REPLACE FUNCTION auth_helpers.get_auth_tenant()
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'auth_helpers', 'public', 'auth'
AS $function$
  SELECT t.id FROM public.tenants t
  INNER JOIN public.profiles p ON p.tenant_id = t.id
  WHERE p.id = (SELECT auth.uid()) AND NOT auth_helpers.usuario_desativado()
    AND NOT EXISTS (SELECT 1 FROM public.tenant_membros m WHERE m.user_id = p.id AND m.tenant_id = p.tenant_id AND NOT m.ativo)
  LIMIT 1;
$function$;

-- 3 e 4. Segundo fator, IP bloqueado, manutenção e somente consulta valem também para quem tem só uma tela do módulo:
-- a permissão da tela passa pela mesma porta (fn_pode_modulo) em vez de ser lida direto do perfil.
CREATE OR REPLACE FUNCTION public.fn_pode_ler_modulo_ou_tela(p_pai text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_perm jsonb;
    v_pai  text := lower(p_pai);
BEGIN
    IF auth_helpers.tenant_suspenso() THEN RETURN false; END IF;   -- ADM-07
    IF public.fn_pode_modulo(p_pai, 'read') THEN
        RETURN true;
    END IF;
    SELECT u.permissoes INTO v_perm
      FROM public.profiles p
      JOIN public.perfis_usuario u ON u.id = p.perfil_id AND u.tenant_id = p.tenant_id
     WHERE p.id = auth.uid();
    IF v_perm IS NULL THEN
        RETURN false;
    END IF;
    IF jsonb_typeof(v_perm) = 'object' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_each(v_perm) kv
             WHERE left(lower(kv.key), length(v_pai) + 1) = v_pai || '_'
               AND jsonb_typeof(kv.value) = 'array'
               AND public.fn_pode_modulo(kv.key, 'read'));
    ELSIF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s) WHERE left(lower(e.s), length(v_pai) + 1) = v_pai || '_' AND public.fn_pode_modulo(e.s, 'read'));
    END IF;
    RETURN false;
END
$function$;

CREATE OR REPLACE FUNCTION public.fn_pode_acao_modulo_ou_tela(p_pai text, p_acao text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_perm jsonb;
    v_pai  text := lower(p_pai);
    v_acao text := lower(p_acao);
BEGIN
    IF auth_helpers.tenant_suspenso() THEN RETURN false; END IF;   -- ADM-07
    IF public.fn_pode_modulo(p_pai, p_acao) THEN
        RETURN true;
    END IF;
    SELECT u.permissoes INTO v_perm
      FROM public.profiles p
      JOIN public.perfis_usuario u ON u.id = p.perfil_id AND u.tenant_id = p.tenant_id
     WHERE p.id = auth.uid();
    IF v_perm IS NULL THEN
        RETURN false;
    END IF;
    IF jsonb_typeof(v_perm) = 'object' THEN
        RETURN EXISTS (
            SELECT 1 FROM jsonb_each(v_perm) kv
             WHERE left(lower(kv.key), length(v_pai) + 1) = v_pai || '_'
               AND jsonb_typeof(kv.value) = 'array'
               AND public.fn_pode_modulo(kv.key, v_acao));
    ELSIF jsonb_typeof(v_perm) = 'array' THEN
        RETURN EXISTS (SELECT 1 FROM jsonb_array_elements_text(v_perm) e(s)
                        WHERE left(lower(e.s), length(v_pai) + 1) = v_pai || '_' AND public.fn_pode_modulo(e.s, v_acao));
    END IF;
    RETURN false;
END
$function$;

-- Mudar ou apagar categoria exige gravar no módulo dela (quem só pesa gado não mexe no plano de categorias do Financeiro).
CREATE OR REPLACE FUNCTION public.fn_pode_alterar_categoria(p_modulo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  SELECT public.fn_pode_modulo('admin_config', 'write') OR CASE lower(coalesce(p_modulo, ''))
    WHEN 'financeiro' THEN public.fn_pode_acao_modulo_ou_tela('financeiro', 'write')
    WHEN 'frota' THEN public.fn_pode_acao_modulo_ou_tela('frota', 'write')
    WHEN 'bovinocultura' THEN public.fn_pode_acao_modulo_ou_tela('bovinocultura', 'write')
    WHEN 'racas' THEN public.fn_pode_acao_modulo_ou_tela('bovinocultura', 'write')
    WHEN 'estoque' THEN public.fn_pode_acao_modulo_ou_tela('logistica', 'write')
    WHEN 'unidades' THEN public.fn_pode_acao_modulo_ou_tela('logistica', 'write')
    ELSE public.fn_pode_acao_modulo_ou_tela('compras', 'write') OR public.fn_pode_acao_modulo_ou_tela('comercial', 'write') OR public.fn_pode_acao_modulo_ou_tela('financeiro', 'write') END;
$function$;
REVOKE ALL ON FUNCTION public.fn_pode_alterar_categoria(text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.fn_pode_alterar_categoria(text) TO authenticated, service_role;
DROP POLICY IF EXISTS categoria_do_modulo_update ON public.categorias_sistema;
CREATE POLICY categoria_do_modulo_update ON public.categorias_sistema AS RESTRICTIVE FOR UPDATE TO authenticated USING (auth_helpers.is_saas_admin() OR public.fn_pode_alterar_categoria(modulo));
DROP POLICY IF EXISTS categoria_do_modulo_delete ON public.categorias_sistema;
CREATE POLICY categoria_do_modulo_delete ON public.categorias_sistema AS RESTRICTIVE FOR DELETE TO authenticated USING (auth_helpers.is_saas_admin() OR public.fn_pode_alterar_categoria(modulo));

-- 5. O custo do animal só nasce do trato (funções do servidor), nunca de gravação direta.
REVOKE INSERT, UPDATE, DELETE ON public.custos_animal FROM authenticated, anon;

-- 6. Manejo, custo e baixa de insumo só em animal e lote da própria empresa e de fazenda que a pessoa acessa.
CREATE OR REPLACE FUNCTION public.fn_manejo_animal_da_fazenda()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_n jsonb := to_jsonb(NEW);
    v_o jsonb := CASE WHEN TG_OP = 'UPDATE' THEN to_jsonb(OLD) END;
    v_animal uuid := nullif(v_n ->> 'animal_id', '')::uuid;
    v_lote   uuid := nullif(v_n ->> 'lote_id', '')::uuid;
    v_tenant uuid; v_fazenda uuid; v_lista uuid[];
BEGIN
    IF auth.uid() IS NOT NULL THEN v_lista := auth_helpers.fazendas_do_usuario(); END IF;
    IF v_animal IS NOT NULL AND (TG_OP = 'INSERT' OR v_o ->> 'animal_id' IS DISTINCT FROM v_n ->> 'animal_id') THEN
        SELECT a.tenant_id, a.fazenda_id INTO v_tenant, v_fazenda FROM public.animais a WHERE a.id = v_animal;
        IF v_tenant IS DISTINCT FROM NEW.tenant_id THEN
            RAISE EXCEPTION 'Animal não pertence ao mesmo tenant do registro.' USING ERRCODE = '42501';
        END IF;
        IF v_lista IS NOT NULL AND v_fazenda IS NOT NULL AND NOT (v_fazenda = ANY (v_lista)) THEN
            RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: o animal está numa fazenda que seu acesso não inclui.' USING ERRCODE = '42501';
        END IF;
    END IF;
    IF v_lote IS NOT NULL AND (TG_OP = 'INSERT' OR v_o ->> 'lote_id' IS DISTINCT FROM v_n ->> 'lote_id') THEN
        SELECT l.tenant_id, l.fazenda_id INTO v_tenant, v_fazenda FROM public.lotes l WHERE l.id = v_lote;
        IF v_tenant IS DISTINCT FROM NEW.tenant_id THEN
            RAISE EXCEPTION 'Lote não pertence ao mesmo tenant do registro.' USING ERRCODE = '42501';
        END IF;
        IF v_lista IS NOT NULL AND v_fazenda IS NOT NULL AND NOT (v_fazenda = ANY (v_lista)) THEN
            RAISE EXCEPTION 'FAZENDA_NAO_PERMITIDA: o lote está numa fazenda que seu acesso não inclui.' USING ERRCODE = '42501';
        END IF;
    END IF;
    RETURN NEW;
END;
$function$;
REVOKE ALL ON FUNCTION public.fn_manejo_animal_da_fazenda() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS a01_animal_da_fazenda ON public.custos_animal;
CREATE TRIGGER a01_animal_da_fazenda BEFORE INSERT OR UPDATE ON public.custos_animal FOR EACH ROW EXECUTE FUNCTION public.fn_manejo_animal_da_fazenda();
DROP TRIGGER IF EXISTS a01_animal_da_fazenda ON public.sanidade;
CREATE TRIGGER a01_animal_da_fazenda BEFORE INSERT OR UPDATE ON public.sanidade FOR EACH ROW EXECUTE FUNCTION public.fn_manejo_animal_da_fazenda();
DROP TRIGGER IF EXISTS a01_animal_da_fazenda ON public.eventos_reprodutivos;
CREATE TRIGGER a01_animal_da_fazenda BEFORE INSERT OR UPDATE ON public.eventos_reprodutivos FOR EACH ROW EXECUTE FUNCTION public.fn_manejo_animal_da_fazenda();
DROP TRIGGER IF EXISTS a01_animal_da_fazenda ON public.sanidade_animais;
CREATE TRIGGER a01_animal_da_fazenda BEFORE INSERT OR UPDATE ON public.sanidade_animais FOR EACH ROW EXECUTE FUNCTION public.fn_manejo_animal_da_fazenda();
DROP TRIGGER IF EXISTS a01_animal_da_fazenda ON public.sanidade_casos;
CREATE TRIGGER a01_animal_da_fazenda BEFORE INSERT OR UPDATE ON public.sanidade_casos FOR EACH ROW EXECUTE FUNCTION public.fn_manejo_animal_da_fazenda();
DROP TRIGGER IF EXISTS a01_animal_da_fazenda ON public.nutricao_animais;
CREATE TRIGGER a01_animal_da_fazenda BEFORE INSERT OR UPDATE ON public.nutricao_animais FOR EACH ROW EXECUTE FUNCTION public.fn_manejo_animal_da_fazenda();
DROP TRIGGER IF EXISTS a01_animal_da_fazenda ON public.protocolo_animais;
CREATE TRIGGER a01_animal_da_fazenda BEFORE INSERT OR UPDATE ON public.protocolo_animais FOR EACH ROW EXECUTE FUNCTION public.fn_manejo_animal_da_fazenda();
DROP TRIGGER IF EXISTS a01_animal_da_fazenda ON public.movimentacoes_estoque;
CREATE TRIGGER a01_animal_da_fazenda BEFORE INSERT OR UPDATE ON public.movimentacoes_estoque FOR EACH ROW EXECUTE FUNCTION public.fn_manejo_animal_da_fazenda();

-- Animal que a pessoa não enxerga não apaga a fazenda já informada no registro.
CREATE OR REPLACE FUNCTION public.trg_inherit_animal_especie_aptidao()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
BEGIN
  IF NEW.animal_id IS NOT NULL THEN
    SELECT COALESCE(NEW.especie_id, a.especie_id), COALESCE(NEW.aptidao_id, a.aptidao_id), COALESCE(NEW.fazenda_id, a.fazenda_id)
      INTO NEW.especie_id, NEW.aptidao_id, NEW.fazenda_id
      FROM (SELECT 1) u LEFT JOIN public.animais a ON a.id = NEW.animal_id;
  END IF;
  RETURN NEW;
END;
$function$;

-- 7. A trilha de auditoria respeita as fazendas da pessoa, como as tabelas de origem.
DROP POLICY IF EXISTS auditoria_restrita_fazenda ON public.audit_logs;
CREATE POLICY auditoria_restrita_fazenda ON public.audit_logs AS RESTRICTIVE FOR SELECT TO authenticated USING (
  (SELECT auth_helpers.fazendas_do_usuario()) IS NULL
  OR user_id = (SELECT auth.uid())
  OR coalesce(new_data ->> 'fazenda_id', old_data ->> 'fazenda_id') IS NULL
  OR coalesce(new_data ->> 'fazenda_id', old_data ->> 'fazenda_id') = ANY ((SELECT auth_helpers.fazendas_do_usuario())::uuid[]::text[]));

-- 8. A chave de API só alcança o que quem a cria pode ler, e ela enxerga a empresa toda.
CREATE OR REPLACE FUNCTION public.api_key_criar(p_nome text, p_escopos text[] DEFAULT NULL::text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_t uuid := auth_helpers.get_auth_tenant(); v_chave text; v_id uuid; v_ok text[] := ARRAY['animais', 'pesagens', 'contas-pagar', 'contas-receber'];
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL THEN
        RAISE EXCEPTION 'Acesso Negado: sessão inválida.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_modulo('admin_config', 'write') THEN
        RAISE EXCEPTION 'Acesso Negado: sem permissão para criar chaves de API.' USING ERRCODE = '42501';
    END IF;
    IF auth_helpers.fazendas_do_usuario() IS NOT NULL THEN
        RAISE EXCEPTION 'A chave de API lê todas as fazendas. Peça a quem tem acesso a todas elas para criar.' USING ERRCODE = '42501';
    END IF;
    IF NOT public.fn_pode_ler_modulo_ou_tela('financeiro') THEN v_ok := array_remove(array_remove(v_ok, 'contas-pagar'), 'contas-receber'); END IF;
    IF NOT public.fn_pode_ler_modulo_ou_tela('bovinocultura') THEN v_ok := array_remove(array_remove(v_ok, 'animais'), 'pesagens'); END IF;
    IF cardinality(v_ok) = 0 OR (cardinality(p_escopos) > 0 AND NOT p_escopos && v_ok) THEN
        RAISE EXCEPTION 'Seu perfil não pode ler esses dados, então a chave também não pode.' USING ERRCODE = '42501';
    END IF;
    IF COALESCE(btrim(p_nome), '') = '' THEN
        RAISE EXCEPTION 'Dê um nome à chave.' USING ERRCODE = '22023';
    END IF;
    IF (SELECT count(*) FROM api_keys WHERE tenant_id = v_t AND revogada_em IS NULL) >= 10 THEN
        RAISE EXCEPTION 'Limite de 10 chaves ativas. Revogue uma antes de criar outra.' USING ERRCODE = 'P0001';
    END IF;
    v_chave := 'tz_' || replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    INSERT INTO api_keys (tenant_id, nome, prefixo, hash, escopos, criado_por)
    VALUES (v_t, left(btrim(p_nome), 80), left(v_chave, 8), encode(sha256(convert_to(v_chave, 'UTF8')), 'hex'),
            COALESCE(ARRAY(SELECT e FROM unnest(p_escopos) e WHERE e = ANY (v_ok)), v_ok), auth.uid())
    RETURNING id INTO v_id;
    PERFORM public.registrar_auditoria('CRIAR_CHAVE_API', 'api_keys', v_id, 'Chave de API criada: ' || left(btrim(p_nome), 80));
    RETURN jsonb_build_object('id', v_id, 'chave', v_chave);
END;
$function$;

-- 9. O frete entra no valor que passa pela alçada, mesmo quando o total enviado não o soma.
CREATE OR REPLACE FUNCTION public.fn_pedido_valor_alcada(p_valor numeric, p_itens jsonb, p_frete numeric)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
    SELECT greatest(coalesce(p_valor, 0), public.fn_pedido_valor_alcada(0, p_itens) + greatest(coalesce(p_frete, 0), 0))
$function$;
REVOKE ALL ON FUNCTION public.fn_pedido_valor_alcada(numeric, jsonb, numeric) FROM PUBLIC, anon;
CREATE OR REPLACE FUNCTION public.fn_pedido_compra_alcada()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_interno boolean := coalesce(current_setting('tauze.pedido_status_interno', true), '') = '1';
    v_exige   integer;
    v_conteudo boolean;
BEGIN
    -- Mudança feita pela Central/notas (interna) ou sem usuário (manutenção, serviço): não passa pela alçada.
    IF v_interno OR auth.uid() IS NULL THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'INSERT' THEN
        -- O status que veio do navegador é ignorado: quem decide é a regra.
        v_exige := public.fn_pedido_alcada_exigida(NEW.tenant_id, public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens, NEW.frete_valor));
        NEW.status := CASE WHEN v_exige > 0 THEN 'pending_approval' ELSE 'ordered' END;
        RETURN NEW;
    END IF;

    IF OLD.status IN ('partial', 'received', 'cancelled', 'canceled')
       AND (NEW.itens IS DISTINCT FROM OLD.itens
            OR NEW.valor_total IS DISTINCT FROM OLD.valor_total
            OR NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id
            OR NEW.frete_valor IS DISTINCT FROM OLD.frete_valor
            OR NEW.desconto IS DISTINCT FROM OLD.desconto) THEN
        RAISE EXCEPTION 'PEDIDO_TRAVADO: pedido recebido ou cancelado não pode ser alterado.';
    END IF;

    v_conteudo := NEW.itens IS DISTINCT FROM OLD.itens
               OR NEW.valor_total IS DISTINCT FROM OLD.valor_total
               OR NEW.frete_valor IS DISTINCT FROM OLD.frete_valor
               OR NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id;

    -- Pedido liberado que muda o que foi aprovado (itens, valor, fornecedor) volta a aguardar quando há alçada.
    IF OLD.status = 'ordered' AND v_conteudo AND NEW.status IS DISTINCT FROM 'cancelled'
       AND public.fn_pedido_alcada_exigida(NEW.tenant_id, public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens, NEW.frete_valor)) > 0 THEN
        NEW.status := 'pending_approval';
        RETURN NEW;
    END IF;

    -- Situação só muda pela Central de Aprovações e pelas notas; a API aceita apenas cancelar.
    IF NEW.status IS DISTINCT FROM OLD.status THEN
        IF OLD.status IN ('ordered', 'pending_approval') AND NEW.status = 'cancelled' THEN
            RETURN NEW;
        END IF;
        RAISE EXCEPTION 'ALCADA: a situação do pedido é definida pela Central de Aprovações e pelas notas de entrada.';
    END IF;
    RETURN NEW;
END
$function$;
CREATE OR REPLACE FUNCTION public.fn_pedido_compra_enfileira()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_stages integer;
    v_email  text;
    v_q      record;
BEGIN
    -- Pedido cancelado: o item que aguardava decisão sai da fila.
    IF TG_OP = 'UPDATE' AND NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
        FOR v_q IN SELECT id, current_stage, ciclo FROM public.approval_queue
                    WHERE tenant_id = NEW.tenant_id AND reference_table = 'pedidos_compra'
                      AND reference_id = NEW.id::text AND status = 'pending'
        LOOP
            INSERT INTO public.approval_decisions (tenant_id, queue_id, ciclo, stage, decision, decided_by, reason)
            VALUES (NEW.tenant_id, v_q.id, v_q.ciclo, coalesce(v_q.current_stage, 1), 'rejected', auth.uid(), 'Pedido cancelado.');
            UPDATE public.approval_queue SET status = 'rejected', rejected_reason = 'Pedido cancelado.' WHERE id = v_q.id;
        END LOOP;
        RETURN NEW;
    END IF;

    IF NEW.status IS DISTINCT FROM 'pending_approval' THEN
        RETURN NEW;
    END IF;
    v_stages := public.fn_pedido_alcada_exigida(NEW.tenant_id, public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens, NEW.frete_valor));
    IF v_stages <= 0 THEN
        RETURN NEW;
    END IF;

    SELECT id, amount INTO v_q FROM public.approval_queue
     WHERE tenant_id = NEW.tenant_id AND reference_table = 'pedidos_compra'
       AND reference_id = NEW.id::text AND status = 'pending'
     LIMIT 1;
    IF FOUND THEN
        -- Pedido aguardando que foi editado: o aprovador passa a ver o valor atual e a aprovação recomeça.
        IF TG_OP = 'UPDATE' AND (NEW.valor_total IS DISTINCT FROM OLD.valor_total
                                 OR NEW.itens IS DISTINCT FROM OLD.itens
                                 OR NEW.fornecedor_id IS DISTINCT FROM OLD.fornecedor_id
                                 OR coalesce(v_q.amount, 0) IS DISTINCT FROM public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens, NEW.frete_valor)) THEN
            PERFORM set_config('app.aprovacao_alterou', '1', true);
            UPDATE public.approval_queue
               SET amount = public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens, NEW.frete_valor), current_stage = 1, total_stages = v_stages,
                   description = 'Pedido ' || coalesce(NEW.numero_pedido, '')
             WHERE id = v_q.id;
            PERFORM set_config('app.aprovacao_alterou', '', true);
        END IF;
        RETURN NEW;
    END IF;

    SELECT u.email INTO v_email FROM auth.users u WHERE u.id = auth.uid();
    INSERT INTO public.approval_queue
        (tenant_id, farm_id, type, reference_id, reference_table, description, requester, amount,
         status, current_stage, total_stages)
    VALUES
        (NEW.tenant_id, NEW.fazenda_id, 'Pedidos de Compra', NEW.id::text, 'pedidos_compra',
         'Pedido ' || coalesce(NEW.numero_pedido, ''), coalesce(lower(v_email), 'Sistema'),
         public.fn_pedido_valor_alcada(NEW.valor_total, NEW.itens, NEW.frete_valor), 'pending', 1, v_stages);
    RETURN NEW;
END
$function$;

-- 10. Dados de venda, contrato e checklist só para quem tem o módulo.
DROP POLICY IF EXISTS leitura_do_modulo ON public.notas_saida_devolucoes;
CREATE POLICY leitura_do_modulo ON public.notas_saida_devolucoes AS RESTRICTIVE FOR SELECT TO authenticated USING ((SELECT public.fn_pode_ler_modulo_ou_tela('comercial')) OR (SELECT public.fn_pode_ler_modulo_ou_tela('financeiro')) OR (SELECT auth_helpers.is_saas_admin()));
DROP POLICY IF EXISTS leitura_do_modulo ON public.contratos_hedge_ajustes;
CREATE POLICY leitura_do_modulo ON public.contratos_hedge_ajustes AS RESTRICTIVE FOR SELECT TO authenticated USING ((SELECT public.fn_pode_ler_modulo_ou_tela('comercial')) OR (SELECT public.fn_pode_ler_modulo_ou_tela('mercado')) OR (SELECT auth_helpers.is_saas_admin()));
DROP POLICY IF EXISTS leitura_do_modulo ON public.vendas_config;
CREATE POLICY leitura_do_modulo ON public.vendas_config AS RESTRICTIVE FOR SELECT TO authenticated USING ((SELECT public.fn_pode_ler_modulo_ou_tela('comercial')) OR (SELECT auth_helpers.is_saas_admin()));
DROP POLICY IF EXISTS leitura_do_modulo ON public.frota_checklists;
CREATE POLICY leitura_do_modulo ON public.frota_checklists AS RESTRICTIVE FOR SELECT TO authenticated USING ((SELECT public.fn_pode_ler_modulo_ou_tela('frota')) OR (SELECT auth_helpers.is_saas_admin()));
