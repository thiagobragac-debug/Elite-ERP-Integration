-- PCT-04d: pendências do PCT-04 decididas pelo dono (09/12/2026).
--
-- 1. Alçada do contas a pagar (FIN-07) passa a cobrir os títulos de nota de entrada, compra de animais,
--    financiamento e Frota. Todos nascem PENDENTE (a baixa é um ato posterior), então o efeito é só este:
--    havendo regra ativa do módulo "Contas a Pagar" que cubra o valor, o título entra na fila e a baixa fica
--    bloqueada até aprovar. Sem regra, nada muda. Os pedidos de compra têm a alçada própria do módulo Compras.
-- 2. Colunas antigas de dados bancários de parceiros (banco, agencia, conta, chave_pix) removidas: o front novo
--    (PCT-04) grava em parceiros_dados_bancarios. Antes de remover, qualquer valor que ainda estivesse na coluna
--    antiga é copiado para a tabela nova (sem sobrescrever o que já existe), e o gatilho de compatibilidade sai.
--    A anonimização LGPD deixa de zerar essas colunas (a linha de dados bancários continua apagada por ela).

CREATE OR REPLACE FUNCTION public.fn_conta_pagar_enfileira_aprovacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE
    v_valor  numeric;
    v_stages int;
    v_email  text;
BEGIN
    -- Aumento de valor depois do lançamento também passa pela alçada (senão bastaria lançar pequeno e editar).
    IF TG_OP = 'UPDATE' AND (upper(coalesce(NEW.status, '')) = 'PAGO' OR coalesce(NEW.valor_total, 0) <= coalesce(OLD.valor_total, 0)) THEN
        RETURN NEW;
    END IF;
    -- Nota de entrada, compra de animais, financiamento e Frota também passam pela alçada (decisão do dono,
    -- 09/12/2026): todos nascem PENDENTE e quem decide o pagamento é a baixa, que fica bloqueada até aprovar.
    -- Parcelado: só a primeira parcela cria o item, no valor do compromisso inteiro.
    IF NEW.grupo_parcelas IS NOT NULL AND coalesce(NEW.parcela_num, 1) > 1 THEN
        RETURN NEW;
    END IF;

    v_valor := CASE WHEN TG_OP = 'UPDATE' THEN coalesce(NEW.valor_total, 0) ELSE coalesce(NEW.valor_original, NEW.valor_total, 0) END
               * CASE WHEN NEW.grupo_parcelas IS NOT NULL THEN greatest(coalesce(NEW.parcela_total, 1), 1) ELSE 1 END;

    SELECT max(r.stages) INTO v_stages
      FROM public.approval_rules r
     WHERE r.tenant_id = NEW.tenant_id
       AND r.module = 'Contas a Pagar'
       AND coalesce(r.active, false)
       AND coalesce(r.min_amount, 0) <= v_valor
       AND (r.max_amount IS NULL OR r.max_amount >= v_valor);
    IF v_stages IS NULL THEN
        RETURN NEW;
    END IF;

    IF EXISTS (SELECT 1 FROM public.approval_queue q
                WHERE q.tenant_id = NEW.tenant_id AND q.reference_table = 'contas_pagar'
                  AND q.reference_id = NEW.id::text) THEN
        -- Já há item: se o valor passou do que foi (ou está sendo) aprovado, o item volta a pendente no valor novo.
        UPDATE public.approval_queue q
           SET amount = v_valor, status = 'pending', current_stage = 1, total_stages = v_stages
         WHERE q.tenant_id = NEW.tenant_id AND q.reference_table = 'contas_pagar'
           AND q.reference_id = NEW.id::text AND coalesce(q.amount, 0) < v_valor;
        RETURN NEW;
    END IF;

    SELECT u.email INTO v_email FROM auth.users u WHERE u.id = auth.uid();

    INSERT INTO public.approval_queue
        (tenant_id, farm_id, type, reference_id, reference_table, description, requester, amount,
         status, current_stage, total_stages)
    VALUES
        (NEW.tenant_id, NEW.fazenda_id, 'Contas a Pagar', NEW.id::text, 'contas_pagar',
         coalesce(NEW.descricao, 'Nova Conta a Pagar'), coalesce(v_email, 'Sistema'), v_valor,
         'pending', 1, v_stages);
    RETURN NEW;
END
$function$;

-- 2.
DROP TRIGGER IF EXISTS trg_parceiros_redireciona_dados_bancarios ON public.parceiros;

INSERT INTO public.parceiros_dados_bancarios (parceiro_id, tenant_id, banco, agencia, conta, chave_pix)
SELECT p.id, p.tenant_id, p.banco, p.agencia, p.conta, p.chave_pix
  FROM public.parceiros p
 WHERE (p.banco IS NOT NULL OR p.agencia IS NOT NULL OR p.conta IS NOT NULL OR p.chave_pix IS NOT NULL)
ON CONFLICT (parceiro_id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.fn_lgpd_anonimizar_core(p_tenant uuid, p_parceiro uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
BEGIN
    UPDATE parceiros SET
        nome = 'Titular anonimizado (LGPD)', fantasia = NULL, cnpj_cpf = NULL, inscricao_estadual = NULL,
        inscricao_municipal = NULL, telefone = NULL, email = NULL, contato = NULL, cep = NULL, tipo_logradouro = NULL,
        logradouro = NULL, numero = NULL, complemento = NULL, bairro = NULL, car = NULL,
        status = 'INATIVO', motivo_status = 'Anonimizado (LGPD)',
        status_alterado_em = now(), anonimizado_em = now(), updated_at = now()
     WHERE id = p_parceiro AND tenant_id = p_tenant;
    DELETE FROM parceiros_dados_bancarios WHERE parceiro_id = p_parceiro AND tenant_id = p_tenant;
    DELETE FROM lgpd_consentimentos WHERE parceiro_id = p_parceiro AND tenant_id = p_tenant;
    DELETE FROM lgpd_anonimizacoes_agendadas WHERE parceiro_id = p_parceiro AND tenant_id = p_tenant;
    INSERT INTO lgpd_anonimizacoes (tenant_id, parceiro_id, motivo) VALUES (p_tenant, p_parceiro, btrim(p_motivo));
END $function$;

DROP FUNCTION IF EXISTS public.trg_parceiros_redireciona_dados_bancarios();

ALTER TABLE public.parceiros
    DROP COLUMN IF EXISTS banco,
    DROP COLUMN IF EXISTS agencia,
    DROP COLUMN IF EXISTS conta,
    DROP COLUMN IF EXISTS chave_pix;
