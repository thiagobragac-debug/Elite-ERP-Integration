-- PCT-35b (Onda 10, 2ª parte): VEN-05, VEN-11, VEN-08 (servidor) e FIN-19 item 2.
-- Gerada a partir das definições VIVAS (trg_contratos_cronograma_limite, trg_contratos_aprovacao) lidas em 2026-12-16.
-- Aplicar com: supabase db query --linked -f (NUNCA db push). Cenário: supabase/tests/cenario_pct35b_contratos.sql
--
-- VEN-05  contratos.valor_fixado = Σ quantidade × preco_unitario das fixações (gatilho); teto do cronograma = GREATEST(valor_total, valor_fixado).
-- VEN-11  não excluir contrato com nota não cancelada, pedido, fixação, hedge, barter ou adiantamento; situação 'canceled' (distrato)
--         e RPC encerrar_contrato(contrato, situacao, motivo); conclusão automática ao atingir o volume (dentro da tolerância).
-- VEN-08  parceiros.tipo_cliente, dados bancários/PIX, prazo padrão; CPF/CNPJ único por tenant.
-- FIN-19  contas_bancarias.ativa.

-- Guarda: a função viva que esta migration reescreve precisa ser a lida na auditoria (md5 do pg_get_functiondef).
DO $$
BEGIN
    IF md5(pg_get_functiondef('public.trg_contratos_cronograma_limite()'::regprocedure)) <> '9410f55e9842d4678633a28f020012e5' THEN
        RAISE EXCEPTION 'trg_contratos_cronograma_limite mudou no banco desde a leitura (md5 esperado 9410f55e...): refazer a migration a partir da definição viva.';
    END IF;
END $$;

-- ===== VEN-05 =====================================================================================
ALTER TABLE public.contratos ADD COLUMN IF NOT EXISTS valor_fixado numeric(14,2) NOT NULL DEFAULT 0;

CREATE OR REPLACE FUNCTION public.trg_contratos_fixacoes_valor()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_id uuid; v numeric;
BEGIN
    FOR v_id IN SELECT DISTINCT x FROM unnest(ARRAY[
        CASE WHEN TG_OP IN ('INSERT','UPDATE') THEN NEW.contrato_id END,
        CASE WHEN TG_OP IN ('DELETE','UPDATE') THEN OLD.contrato_id END]) x WHERE x IS NOT NULL
    LOOP
        SELECT COALESCE(round(SUM(quantidade * preco_unitario), 2), 0) INTO v
          FROM public.contratos_fixacoes WHERE contrato_id = v_id;
        UPDATE public.contratos SET valor_fixado = v WHERE id = v_id AND valor_fixado IS DISTINCT FROM v;
    END LOOP;
    RETURN NULL;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_contratos_fixacoes_valor() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_contratos_fixacoes_valor ON public.contratos_fixacoes;
CREATE TRIGGER trg_contratos_fixacoes_valor AFTER INSERT OR UPDATE OR DELETE ON public.contratos_fixacoes
    FOR EACH ROW EXECUTE FUNCTION public.trg_contratos_fixacoes_valor();

-- Histórico (contratos que já têm fixações)
UPDATE public.contratos c SET valor_fixado = s.v
  FROM (SELECT contrato_id, round(SUM(quantidade * preco_unitario), 2) v FROM public.contratos_fixacoes GROUP BY 1) s
 WHERE s.contrato_id = c.id AND c.valor_fixado IS DISTINCT FROM s.v;

CREATE OR REPLACE FUNCTION public.trg_contratos_cronograma_limite()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE v_total numeric; v_fix numeric; v_teto numeric; v_ja numeric;
BEGIN
    SELECT valor_total, valor_fixado INTO v_total, v_fix FROM public.contratos WHERE id = NEW.contrato_id;
    v_teto := GREATEST(COALESCE(v_total, 0), COALESCE(v_fix, 0));
    SELECT COALESCE(SUM(valor), 0) INTO v_ja FROM public.contratos_cronograma
     WHERE contrato_id = NEW.contrato_id AND id IS DISTINCT FROM NEW.id;
    IF v_teto > 0 AND v_ja + NEW.valor > v_teto + 0.01 THEN
        RAISE EXCEPTION 'O cronograma passa do valor do contrato: contrato R$ %, já programado R$ %, nova parcela R$ %.',
            public.fmt_brl(v_teto), public.fmt_brl(v_ja), public.fmt_brl(NEW.valor);
    END IF;
    RETURN NEW;
END
$function$;

-- ===== VEN-11 =====================================================================================
ALTER TABLE public.contratos
    ADD COLUMN IF NOT EXISTS encerramento_motivo text,
    ADD COLUMN IF NOT EXISTS encerrado_em timestamptz,
    ADD COLUMN IF NOT EXISTS encerrado_por uuid;

ALTER TABLE public.contratos DROP CONSTRAINT IF EXISTS contratos_status_valido;
ALTER TABLE public.contratos ADD CONSTRAINT contratos_status_valido CHECK (status IN ('active', 'completed', 'canceled')) NOT VALID;
ALTER TABLE public.contratos VALIDATE CONSTRAINT contratos_status_valido;

CREATE OR REPLACE FUNCTION public.trg_contratos_protege_exclusao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE v_msg text[] := ARRAY[]::text[]; n int;
BEGIN
    SELECT count(*) INTO n FROM public.notas_saida WHERE contrato_id = OLD.id AND status IS DISTINCT FROM 'canceled';
    IF n > 0 THEN v_msg := v_msg || (n || ' nota(s) de venda'); END IF;
    SELECT count(*) INTO n FROM public.pedidos_venda WHERE contrato_id = OLD.id;
    IF n > 0 THEN v_msg := v_msg || (n || ' pedido(s)'); END IF;
    SELECT count(*) INTO n FROM public.contratos_fixacoes WHERE contrato_id = OLD.id;
    IF n > 0 THEN v_msg := v_msg || (n || ' fixação(ões) de preço'); END IF;
    SELECT count(*) INTO n FROM public.contratos_hedge WHERE contrato_id = OLD.id;
    IF n > 0 THEN v_msg := v_msg || (n || ' hedge(s)'); END IF;
    SELECT count(*) INTO n FROM public.contratos_barter WHERE contrato_id = OLD.id;
    IF n > 0 THEN v_msg := v_msg || (n || ' barter(s)'); END IF;
    SELECT count(*) INTO n FROM public.adiantamentos WHERE contrato_id = OLD.id;
    IF n > 0 THEN v_msg := v_msg || (n || ' adiantamento(s)'); END IF;
    IF array_length(v_msg, 1) > 0 THEN
        RAISE EXCEPTION 'Este contrato não pode ser excluído: tem %. Use "Encerrar contrato" (concluído ou distratado) com o motivo.',
            array_to_string(v_msg, ', ');
    END IF;
    RETURN OLD;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_contratos_protege_exclusao() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_contratos_protege_exclusao ON public.contratos;
CREATE TRIGGER trg_contratos_protege_exclusao BEFORE DELETE ON public.contratos
    FOR EACH ROW EXECUTE FUNCTION public.trg_contratos_protege_exclusao();

CREATE OR REPLACE FUNCTION public.encerrar_contrato(p_id uuid, p_situacao text, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
DECLARE c public.contratos%ROWTYPE;
BEGIN
    IF NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não pode encerrar contratos.';
    END IF;
    IF p_situacao NOT IN ('completed', 'canceled') THEN
        RAISE EXCEPTION 'Situação inválida: use concluído ou distratado.';
    END IF;
    IF length(trim(coalesce(p_motivo, ''))) < 5 THEN
        RAISE EXCEPTION 'Informe o motivo do encerramento (mínimo 5 caracteres).';
    END IF;
    SELECT * INTO c FROM public.contratos WHERE id = p_id FOR UPDATE;
    IF NOT FOUND OR NOT (c.tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin()) THEN
        RAISE EXCEPTION 'Contrato não encontrado.';
    END IF;
    IF c.status <> 'active' THEN
        RAISE EXCEPTION 'O contrato já está encerrado.';
    END IF;
    UPDATE public.contratos
       SET status = p_situacao, encerramento_motivo = trim(p_motivo), encerrado_em = now(), encerrado_por = auth.uid()
     WHERE id = c.id;
    RETURN jsonb_build_object('id', c.id, 'status', p_situacao);
END
$function$;
REVOKE ALL ON FUNCTION public.encerrar_contrato(uuid, text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.encerrar_contrato(uuid, text, text) TO authenticated, service_role;

-- Conclusão automática: volume entregue dentro da tolerância (VEN-04) fecha o contrato; se o volume cair (nota cancelada)
-- e o encerramento foi automático (sem motivo), o contrato volta a vigente.
CREATE OR REPLACE FUNCTION public.trg_contratos_conclusao_automatica()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
DECLARE v_minimo numeric;
BEGIN
    IF COALESCE(NEW.quantidade, 0) <= 0 THEN RETURN NEW; END IF;
    v_minimo := NEW.quantidade * (1 - COALESCE(NEW.tolerancia_pct, 0) / 100.0);
    IF NEW.status = 'active' AND NEW.volume_entregue >= v_minimo THEN
        NEW.status := 'completed';
        NEW.encerrado_em := now();
    ELSIF NEW.status = 'completed' AND NEW.encerramento_motivo IS NULL AND NEW.volume_entregue < v_minimo THEN
        NEW.status := 'active';
        NEW.encerrado_em := NULL;
    END IF;
    RETURN NEW;
END
$function$;
REVOKE ALL ON FUNCTION public.trg_contratos_conclusao_automatica() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS trg_contratos_conclusao_automatica ON public.contratos;
CREATE TRIGGER trg_contratos_conclusao_automatica BEFORE UPDATE OF volume_entregue ON public.contratos
    FOR EACH ROW WHEN (NEW.volume_entregue IS DISTINCT FROM OLD.volume_entregue)
    EXECUTE FUNCTION public.trg_contratos_conclusao_automatica();

-- ===== VEN-08 =====================================================================================
ALTER TABLE public.parceiros
    ADD COLUMN IF NOT EXISTS tipo_cliente text,
    ADD COLUMN IF NOT EXISTS prazo_pagamento_dias integer,
    ADD COLUMN IF NOT EXISTS banco text,
    ADD COLUMN IF NOT EXISTS agencia text,
    ADD COLUMN IF NOT EXISTS conta text,
    ADD COLUMN IF NOT EXISTS chave_pix text;
ALTER TABLE public.parceiros DROP CONSTRAINT IF EXISTS parceiros_tipo_cliente_valido;
ALTER TABLE public.parceiros ADD CONSTRAINT parceiros_tipo_cliente_valido
    CHECK (tipo_cliente IS NULL OR tipo_cliente IN ('FRIGORIFICO','LEILOEIRA','PRODUTOR','CONFINADOR','COOPERATIVA','OUTRO'));
ALTER TABLE public.parceiros DROP CONSTRAINT IF EXISTS parceiros_prazo_pagamento_valido;
ALTER TABLE public.parceiros ADD CONSTRAINT parceiros_prazo_pagamento_valido
    CHECK (prazo_pagamento_dias IS NULL OR (prazo_pagamento_dias >= 0 AND prazo_pagamento_dias <= 365));
CREATE UNIQUE INDEX IF NOT EXISTS uq_parceiros_documento_tenant
    ON public.parceiros (tenant_id, (regexp_replace(cnpj_cpf, '\D', '', 'g')))
 WHERE coalesce(regexp_replace(cnpj_cpf, '\D', '', 'g'), '') <> '';

-- ===== FIN-19 item 2 ==============================================================================
ALTER TABLE public.contas_bancarias ADD COLUMN IF NOT EXISTS ativa boolean NOT NULL DEFAULT true;
