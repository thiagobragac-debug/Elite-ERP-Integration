-- Auditoria: uma linha por evento, com todos os campos preenchidos.
--
-- Hoje movimentacoes_estoque, lotes, contas_pagar e contas_receber tinham DOIS gatilhos de
-- auditoria, cada um gravando um formato diferente em audit_logs:
--   process_audit_log (19 tabelas): entity / entity_id / description, SEM usuário
--   fn_audit_log      (4 tabelas) : user_id / user_email / table_name / record_id, SEM entity/description
-- A tela de Auditoria lê só o formato de process_audit_log, então as linhas do outro gatilho
-- apareciam em branco (e as de process_audit_log apareciam sem operador).
--
-- Agora process_audit_log grava o formato completo (os dois conjuntos de campos + usuário) e
-- o gatilho duplicado das 4 tabelas é removido. O histórico já gravado não é alterado.

CREATE OR REPLACE FUNCTION public.process_audit_log()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    t_id uuid;
    ident text;
    final_desc text;
    rec_jsonb jsonb;
    v_id uuid;
BEGIN
    -- Captura do tenant_id
    IF (TG_OP = 'DELETE') THEN
        t_id := OLD.tenant_id;
        rec_jsonb := to_jsonb(OLD);
        v_id := OLD.id;
    ELSE
        t_id := NEW.tenant_id;
        rec_jsonb := to_jsonb(NEW);
        v_id := NEW.id;
    END IF;

    -- Tentar encontrar um identificador humano de forma robusta (sem quebrar se a coluna não existir)
    ident := COALESCE(
        rec_jsonb ->> 'brinco',
        rec_jsonb ->> 'nome',
        rec_jsonb ->> 'descricao',
        rec_jsonb ->> 'numero_pedido',
        rec_jsonb ->> 'id'
    );

    -- Tradução amigável da ação
    final_desc := CASE
        WHEN TG_OP = 'INSERT' THEN 'Novo registro: ' || ident
        WHEN TG_OP = 'UPDATE' THEN 'Atualização: ' || ident
        WHEN TG_OP = 'DELETE' THEN 'Exclusão: ' || ident
        ELSE TG_OP || ': ' || ident
    END;

    -- Gravação na tabela de auditoria (formato completo: entidade + quem fez)
    INSERT INTO public.audit_logs (
        tenant_id,
        user_id,
        user_email,
        action,
        entity,
        entity_id,
        table_name,
        record_id,
        description,
        old_data,
        new_data,
        created_at
    ) VALUES (
        t_id,
        auth.uid(),
        auth.jwt() ->> 'email',
        TG_OP,
        TG_TABLE_NAME,
        v_id,
        TG_TABLE_NAME,
        v_id,
        final_desc,
        CASE WHEN TG_OP IN ('UPDATE', 'DELETE') THEN row_to_json(OLD)::jsonb ELSE NULL END,
        CASE WHEN TG_OP IN ('INSERT', 'UPDATE') THEN row_to_json(NEW)::jsonb ELSE NULL END,
        now()
    );

    RETURN NULL;
END;
$function$;

-- Remove o gatilho duplicado (fn_audit_log) onde process_audit_log já audita a mesma tabela.
DO $$
DECLARE
    v_trg RECORD;
BEGIN
    FOR v_trg IN
        SELECT t.tgname, c.relname
          FROM pg_trigger t
          JOIN pg_class c ON c.oid = t.tgrelid
          JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'public'
          JOIN pg_proc p ON p.oid = t.tgfoid
         WHERE p.proname = 'fn_audit_log'
           AND NOT t.tgisinternal
           AND EXISTS (SELECT 1 FROM pg_trigger t2
                         JOIN pg_proc p2 ON p2.oid = t2.tgfoid
                        WHERE t2.tgrelid = t.tgrelid AND p2.proname = 'process_audit_log'
                          AND NOT t2.tgisinternal)
    LOOP
        EXECUTE format('DROP TRIGGER %I ON public.%I', v_trg.tgname, v_trg.relname);
    END LOOP;
END $$;
