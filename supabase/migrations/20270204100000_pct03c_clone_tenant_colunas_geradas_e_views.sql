-- PCT-03c: clone_tenant_from_template deixa de falhar (colunas geradas e views)
--
-- As duas formas da funcao (1 e 4 argumentos) varriam information_schema.columns
-- atras de toda "tabela" com tenant_id e copiavam TODAS as colunas. Dois defeitos:
--   1. Coluna gerada (frota_apontamentos.custo_total e manutencao_frota_itens.custo_total)
--      nao aceita valor no INSERT: erro 428C9. O mesmo vale para identity GENERATED ALWAYS.
--   2. information_schema.columns lista tambem as views. A forma de 1 argumento nao filtrava
--      por tipo e tentava INSERT em animal_events_timeline: erro 55000 (view nao e
--      inserivel). A forma de 4 argumentos ja filtrava BASE TABLE.
--
-- Correcao: a lista de tabelas vem de pg_class (so relkind r/p e que nao seja particao,
-- para nao clonar duas vezes) e a lista de colunas vem de pg_attribute, sem as colunas
-- geradas e sem identity ALWAYS, na ordem do attnum.
--
--   3. A forma de 4 argumentos terminava com DELETE FROM public.saas_audit_logs WHERE tenant_id = ...,
--      mas essa tabela nao tem coluna tenant_id: erro 42703 no ultimo passo, que so apareceria depois
--      de corrigir os dois defeitos acima. O DELETE saiu (ver o comentario no passo 4).
--
--   4. A forma de 1 argumento nao tinha ON CONFLICT DO NOTHING: um cliente novo ja nasce com linhas
--      semeadas por gatilho (ex.: estoque_ncms) e o clone parava em 23505. Agora usa o mesmo
--      ON CONFLICT DO NOTHING da forma de 4 argumentos.
--
-- O resto do corpo e o da definicao VIVA, sem mudanca: guarda de plataforma
-- (is_saas_admin de proposito, a funcao e do painel e nao tem tenant do chamador),
-- search_path fixo do PCT-03f (4 args: public, extensions, pg_temp, porque chama
-- uuid_generate_v5 em SQL dinamico; 1 arg: public, pg_temp), mapeamento determinístico
-- de uuid e limpeza dos logs copiados. CREATE OR REPLACE zera o proconfig, por isso o
-- SET search_path vai repetido aqui.

CREATE OR REPLACE FUNCTION public.clone_tenant_from_template(p_new_tenant_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'pg_temp'
AS $function$
DECLARE
    v_master_tenant_id uuid := '00000000-0000-0000-0000-000000000000';
    v_rel oid;
    v_table text;
    v_columns text;
    v_sql text;
    -- Tabelas ignoradas pois são exclusivas do tenant ou já geradas no código
    v_tables_to_exclude text[] := ARRAY['tenants', 'unidades', 'fazendas', 'profiles', 'audit_logs', 'saas_audit_logs'];
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: operacao restrita a administracao da plataforma.' USING ERRCODE = '42501'; END IF;
    -- So tabelas de verdade (relkind r/p), nunca views, e sem particoes (a tabela mae cobre)
    FOR v_rel, v_table IN
        SELECT c.oid, c.relname::text
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_attribute t ON t.attrelid = c.oid AND t.attname = 'tenant_id' AND NOT t.attisdropped
        WHERE n.nspname = 'public'
          AND c.relkind IN ('r', 'p')
          AND NOT c.relispartition
          AND c.relname::text != ALL(v_tables_to_exclude)
        ORDER BY c.relname
    LOOP
        -- Sem colunas geradas nem identity ALWAYS: o banco recalcula essas
        SELECT string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum) INTO v_columns
        FROM pg_attribute a
        WHERE a.attrelid = v_rel AND a.attnum > 0 AND NOT a.attisdropped
          AND a.attgenerated = '' AND a.attidentity <> 'a'
          AND a.attname NOT IN ('id', 'tenant_id');

        IF v_columns IS NOT NULL THEN
            v_sql := format(
                'INSERT INTO public.%I (%s, tenant_id) SELECT %s, %L FROM public.%I WHERE tenant_id = %L ON CONFLICT DO NOTHING',
                v_table, v_columns, v_columns, p_new_tenant_id, v_table, v_master_tenant_id
            );
            EXECUTE v_sql;
        END IF;
    END LOOP;
END;
$function$;

CREATE OR REPLACE FUNCTION public.clone_tenant_from_template(p_new_tenant_id uuid, p_nome text, p_documento text, p_is_demo boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'extensions', 'pg_temp'
AS $function$
DECLARE
    v_master_tenant_id uuid := '00000000-0000-0000-0000-000000000000';
    v_rel oid;
    v_table text;
    v_columns_insert text;
    v_columns_select text;
    v_sql text;
    v_tables_to_exclude text[] := ARRAY['tenants', 'unidades', 'fazendas', 'profiles', 'audit_logs', 'saas_audit_logs'];
    v_razao_social text;
    v_doc text;
BEGIN /*guarda-onda7*/ IF auth.uid() IS NOT NULL AND NOT auth_helpers.is_saas_admin() THEN RAISE EXCEPTION 'Acesso Negado: operacao restrita a administracao da plataforma.' USING ERRCODE = '42501'; END IF;
    -- 1. Desabilitar verificação de Foreign Keys temporariamente nesta transação
    -- Isso previne erros de dependência se a ordem das tabelas for arbitrária
    SET LOCAL session_replication_role = 'replica';

    -- 2. Criar Empresa Matriz Base
    IF p_is_demo THEN
        v_razao_social := p_nome || ' (DEMO)';
        v_doc := '00.000.000/0001-00';
    ELSE
        v_razao_social := p_nome;
        v_doc := COALESCE(p_documento, '');
    END IF;

    -- Se já inserido via RPC auxiliar, não vai falhar graças ao ON CONFLICT DO NOTHING
    INSERT INTO public.unidades (tenant_id, nome, razao_social, documento, tipo)
    VALUES (p_new_tenant_id, p_nome, v_razao_social, v_doc, 'MATRIZ')
    ON CONFLICT DO NOTHING;

    -- 3. Clonagem Dinâmica com Mapeamento Determinístico
    -- So tabelas de verdade (relkind r/p), nunca views, e sem particoes (a tabela mae cobre)
    FOR v_rel, v_table IN
        SELECT c.oid, c.relname::text
        FROM pg_class c
        JOIN pg_namespace n ON n.oid = c.relnamespace
        JOIN pg_attribute t ON t.attrelid = c.oid AND t.attname = 'tenant_id' AND NOT t.attisdropped
        WHERE n.nspname = 'public'
          AND c.relkind IN ('r', 'p')
          AND NOT c.relispartition
          AND c.relname::text != ALL(v_tables_to_exclude)
        ORDER BY c.relname
    LOOP
        -- Construir colunas para INSERT (todas exceto tenant_id, as geradas e identity ALWAYS:
        -- o banco recalcula essas e recusa valor explicito com 428C9)
        SELECT string_agg(quote_ident(a.attname), ', ' ORDER BY a.attnum) INTO v_columns_insert
        FROM pg_attribute a
        WHERE a.attrelid = v_rel AND a.attnum > 0 AND NOT a.attisdropped
          AND a.attgenerated = '' AND a.attidentity <> 'a'
          AND a.attname != 'tenant_id';

        -- Construir colunas para SELECT com remapeamento (mesma lista, mesma ordem)
        SELECT string_agg(
            CASE
                -- Ignorar colunas de FK globais (não remapeá-las para a namespace do tenant)
                WHEN a.attname IN ('user_id', 'created_by', 'updated_by', 'aprovador_id', 'solicitante_id') THEN quote_ident(a.attname)

                -- Mapear UUIDs locais (ex: id, lote_id, produto_id) determinísticamente.
                -- uuid_generate_v5 vai gerar sempre o mesmo uuid baseado no p_new_tenant_id + string do old_id
                WHEN a.atttypid = 'uuid'::regtype THEN
                    format('CASE WHEN %I IS NULL THEN NULL ELSE uuid_generate_v5(%L::uuid, %I::text) END', a.attname, p_new_tenant_id, a.attname)

                -- Copiar valores comuns
                ELSE quote_ident(a.attname)
            END,
            ', ' ORDER BY a.attnum
        ) INTO v_columns_select
        FROM pg_attribute a
        WHERE a.attrelid = v_rel AND a.attnum > 0 AND NOT a.attisdropped
          AND a.attgenerated = '' AND a.attidentity <> 'a'
          AND a.attname != 'tenant_id';

        IF v_columns_insert IS NOT NULL AND v_columns_select IS NOT NULL THEN
            v_sql := format(
                'INSERT INTO public.%I (%s, tenant_id) SELECT %s, %L FROM public.%I WHERE tenant_id = %L ON CONFLICT DO NOTHING',
                v_table, v_columns_insert, v_columns_select, p_new_tenant_id, v_table, v_master_tenant_id
            );
            EXECUTE v_sql;
        END IF;
    END LOOP;

    -- 4. Limpar logs indesejados originados no master e copiados.
    -- saas_audit_logs nao entra aqui: nao tem tenant_id (so target_tenant_id), o clone nunca a copia e
    -- apagar por target_tenant_id destruiria o registro de quem criou o cliente.
    DELETE FROM public.audit_logs WHERE tenant_id = p_new_tenant_id;
END;
$function$;

-- Confere que a regra do PCT-03f continua valendo (o REPLACE zera o proconfig)
DO $$
DECLARE v_sem text;
BEGIN
    SELECT string_agg(p.oid::regprocedure::text, ', ') INTO v_sem
    FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace
      AND p.proname = 'clone_tenant_from_template'
      AND NOT EXISTS (SELECT 1 FROM unnest(coalesce(p.proconfig, ARRAY[]::text[])) c WHERE c LIKE 'search_path=%');
    IF v_sem IS NOT NULL THEN
        RAISE EXCEPTION 'PCT-03c: clone_tenant_from_template sem search_path: %', v_sem;
    END IF;
END $$;
