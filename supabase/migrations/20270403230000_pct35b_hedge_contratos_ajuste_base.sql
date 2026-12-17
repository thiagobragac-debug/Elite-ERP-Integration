-- PCT-35b / VEN-06: hedge medido contra o preço de AJUSTE do contrato futuro (não contra o físico à vista), com número de
-- contratos, tamanho do contrato configurável, custos, ajuste diário digitado e base da praça. Só estende o que existe:
-- contratos_hedge ganha colunas (todas opcionais: hedge antigo continua valendo); vendas_config ganha tamanho do contrato e base.
-- O tamanho do contrato NÃO é fixado em código: cada fazenda informa o da especificação vigente da B3 (confirmar).
-- Cenário: supabase/tests/cenario_pct35b_hedge.sql. Nenhuma função viva é reescrita.

ALTER TABLE public.vendas_config
    ADD COLUMN IF NOT EXISTS hedge_tamanho_contrato_arroba numeric CHECK (hedge_tamanho_contrato_arroba IS NULL OR hedge_tamanho_contrato_arroba > 0),
    ADD COLUMN IF NOT EXISTS diferencial_base_praca numeric NOT NULL DEFAULT 0;
COMMENT ON COLUMN public.vendas_config.hedge_tamanho_contrato_arroba IS 'Arrobas por contrato futuro (especificação vigente da B3; informar, não é fixado no código).';
COMMENT ON COLUMN public.vendas_config.diferencial_base_praca IS 'Base da praça em R$/@, com sinal: preço físico esperado = preço travado + base.';

ALTER TABLE public.contratos_hedge
    ADD COLUMN IF NOT EXISTS contratos_qtd int CHECK (contratos_qtd IS NULL OR contratos_qtd > 0),
    ADD COLUMN IF NOT EXISTS tamanho_contrato_arroba numeric CHECK (tamanho_contrato_arroba IS NULL OR tamanho_contrato_arroba > 0),
    ADD COLUMN IF NOT EXISTS preco_ajuste_atual numeric CHECK (preco_ajuste_atual IS NULL OR preco_ajuste_atual > 0),
    ADD COLUMN IF NOT EXISTS preco_ajuste_data date,
    ADD COLUMN IF NOT EXISTS custos numeric NOT NULL DEFAULT 0 CHECK (custos >= 0);

-- Número de contratos × tamanho define o volume protegido: o servidor impede os dois números discordarem.
CREATE OR REPLACE FUNCTION public.trg_hedge_volume_por_contratos()
RETURNS trigger LANGUAGE plpgsql SET search_path = public AS $f$
BEGIN
    IF (NEW.contratos_qtd IS NULL) <> (NEW.tamanho_contrato_arroba IS NULL) THEN
        RAISE EXCEPTION 'Informe o número de contratos e o tamanho do contrato (@), ou nenhum dos dois.';
    END IF;
    IF NEW.contratos_qtd IS NOT NULL THEN
        NEW.quantidade_arroba := NEW.contratos_qtd * NEW.tamanho_contrato_arroba;
    END IF;
    RETURN NEW;
END
$f$;
DROP TRIGGER IF EXISTS trg_hedge_volume_por_contratos ON public.contratos_hedge;
CREATE TRIGGER trg_hedge_volume_por_contratos BEFORE INSERT OR UPDATE ON public.contratos_hedge
    FOR EACH ROW EXECUTE FUNCTION public.trg_hedge_volume_por_contratos();

-- Ajuste diário digitado (valor creditado/debitado pela corretora). Posição vendida: ganha quando o ajuste cai.
CREATE TABLE IF NOT EXISTS public.contratos_hedge_ajustes (
    id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
    tenant_id     uuid NOT NULL,
    hedge_id      uuid NOT NULL REFERENCES public.contratos_hedge(id) ON DELETE CASCADE,
    data          date NOT NULL,
    preco_ajuste  numeric NOT NULL CHECK (preco_ajuste > 0),
    valor         numeric NOT NULL,
    created_by    uuid DEFAULT auth.uid(),
    created_at    timestamptz NOT NULL DEFAULT now(),
    UNIQUE (hedge_id, data)
);
CREATE INDEX IF NOT EXISTS idx_hedge_ajustes_hedge ON public.contratos_hedge_ajustes (hedge_id, data);
ALTER TABLE public.contratos_hedge_ajustes ENABLE ROW LEVEL SECURITY;
CREATE POLICY hedge_ajustes_select ON public.contratos_hedge_ajustes FOR SELECT TO authenticated
    USING (tenant_id = auth_helpers.get_auth_tenant() OR auth_helpers.is_saas_admin());
-- escrita só pela função abaixo (mantém o preço de ajuste atual do hedge em sincronia)
REVOKE ALL ON public.contratos_hedge_ajustes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.contratos_hedge_ajustes TO authenticated;

CREATE OR REPLACE FUNCTION public.hedge_registrar_ajuste(p_hedge uuid, p_data date, p_preco numeric)
RETURNS numeric
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE
    v_t uuid := auth_helpers.get_tenant_efetivo(); h public.contratos_hedge%ROWTYPE;
    v_ant_preco numeric; v_ant_data date; v_valor numeric;
BEGIN
    IF auth.uid() IS NULL OR v_t IS NULL OR NOT public.fn_pode_modulo('comercial_pedidos', 'write') THEN
        RAISE EXCEPTION 'Seu perfil não pode registrar ajuste de hedge.' USING ERRCODE = '42501';
    END IF;
    IF p_preco IS NULL OR p_preco <= 0 OR p_data IS NULL THEN
        RAISE EXCEPTION 'Informe a data e o preço de ajuste (R$/@) maiores que zero.';
    END IF;
    SELECT * INTO h FROM public.contratos_hedge WHERE id = p_hedge AND tenant_id = v_t FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Hedge não encontrado.'; END IF;
    IF h.status <> 'ABERTA' THEN RAISE EXCEPTION 'O hedge está encerrado: não recebe mais ajuste.'; END IF;
    SELECT a.preco_ajuste, a.data INTO v_ant_preco, v_ant_data
      FROM public.contratos_hedge_ajustes a WHERE a.hedge_id = p_hedge ORDER BY a.data DESC LIMIT 1;
    IF v_ant_data IS NOT NULL AND p_data <= v_ant_data THEN
        RAISE EXCEPTION 'Já existe ajuste em %: informe uma data posterior.', to_char(v_ant_data, 'DD/MM/YYYY');
    END IF;
    -- 1º ajuste parte do preço travado; os seguintes, do ajuste anterior. Soma dos valores = (travado − ajuste atual) × @.
    v_valor := round((COALESCE(v_ant_preco, h.preco_travado) - p_preco) * h.quantidade_arroba, 2);
    INSERT INTO public.contratos_hedge_ajustes (tenant_id, hedge_id, data, preco_ajuste, valor)
        VALUES (v_t, p_hedge, p_data, p_preco, v_valor);
    UPDATE public.contratos_hedge SET preco_ajuste_atual = p_preco, preco_ajuste_data = p_data WHERE id = p_hedge;
    RETURN v_valor;
END
$function$;

CREATE OR REPLACE FUNCTION public.definir_config_hedge(p_tamanho numeric, p_base numeric)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public'
AS $function$
DECLARE v_tenant uuid := auth_helpers.get_tenant_efetivo();
BEGIN
    IF v_tenant IS NULL OR NOT public.fn_pode_modulo('comercial_pedidos', 'approve') THEN
        RAISE EXCEPTION 'Seu perfil não pode definir a configuração de hedge.' USING ERRCODE = '42501';
    END IF;
    IF p_tamanho IS NOT NULL AND p_tamanho <= 0 THEN RAISE EXCEPTION 'O tamanho do contrato deve ser maior que zero.'; END IF;
    PERFORM auth_helpers.suporte_registrar_acao(v_tenant, 'config_hedge_alterada',
        jsonb_build_object('tamanho', p_tamanho, 'base', COALESCE(p_base, 0)));
    INSERT INTO public.vendas_config AS c (tenant_id, hedge_tamanho_contrato_arroba, diferencial_base_praca, updated_by, updated_at)
    VALUES (v_tenant, p_tamanho, COALESCE(p_base, 0), auth.uid(), now())
    ON CONFLICT (tenant_id) DO UPDATE
        SET hedge_tamanho_contrato_arroba = p_tamanho, diferencial_base_praca = COALESCE(p_base, 0),
            updated_by = auth.uid(), updated_at = now();
    RETURN jsonb_build_object('tamanho', p_tamanho, 'base', COALESCE(p_base, 0));
END
$function$;

REVOKE ALL ON FUNCTION public.hedge_registrar_ajuste(uuid, date, numeric) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.definir_config_hedge(numeric, numeric) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.hedge_registrar_ajuste(uuid, date, numeric) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.definir_config_hedge(numeric, numeric) TO authenticated, service_role;
