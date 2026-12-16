-- PCT-36c (FRO-16): custo por hora com decomposicao: combustivel, manutencao, depreciacao, pneus, fixos
-- (seguro/licenciamento dos documentos, aluguel e juros do capital) e operador.
-- Colunas novas + visao nova (vw_frota_custo_composicao, security_invoker) lida sobre vw_frota_custo_maquina;
-- a visao de custo existente nao e alterada.
ALTER TABLE public.frota_operadores ADD COLUMN IF NOT EXISTS custo_hora numeric CHECK (custo_hora IS NULL OR custo_hora >= 0);
ALTER TABLE public.frota_apontamentos ADD COLUMN IF NOT EXISTS custo_operador numeric NOT NULL DEFAULT 0;
ALTER TABLE public.maquinas ADD COLUMN IF NOT EXISTS aluguel_mensal numeric CHECK (aluguel_mensal IS NULL OR aluguel_mensal >= 0);
ALTER TABLE public.maquinas ADD COLUMN IF NOT EXISTS taxa_juros_aa numeric NOT NULL DEFAULT 6 CHECK (taxa_juros_aa >= 0 AND taxa_juros_aa <= 100);

-- Custo do operador no apontamento: uso x custo/hora do operador (pelo nome), quando ele tem custo informado.
CREATE OR REPLACE FUNCTION public.fn_frota_apontamento_custo_operador()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
DECLARE
    v_ch numeric;
BEGIN
    SELECT o.custo_hora INTO v_ch FROM public.frota_operadores o
     WHERE o.tenant_id = NEW.tenant_id AND NEW.operador IS NOT NULL AND lower(btrim(o.nome)) = lower(btrim(NEW.operador))
     ORDER BY o.ativo DESC, o.created_at DESC LIMIT 1;
    NEW.custo_operador := round(COALESCE(NEW.uso, 0) * COALESCE(v_ch, 0), 2);
    RETURN NEW;
END;
$function$;
DROP TRIGGER IF EXISTS tg_frota_apontamento_custo_operador ON public.frota_apontamentos;
CREATE TRIGGER tg_frota_apontamento_custo_operador BEFORE INSERT OR UPDATE OF uso, operador ON public.frota_apontamentos
    FOR EACH ROW EXECUTE FUNCTION public.fn_frota_apontamento_custo_operador();

CREATE OR REPLACE VIEW public.vw_frota_custo_composicao WITH (security_invoker = true) AS
 WITH base AS (
    SELECT c.maquina_id, c.tenant_id, c.fazenda_id, c.maquina_nome, c.usa_km, c.dias_janela, c.uso,
           c.combustivel, c.manutencao, c.depreciacao, c.depreciacao_por_unidade,
           m.valor_compra, COALESCE(m.valor_residual_pct, 0) AS residual_pct, COALESCE(m.aluguel_mensal, 0) AS aluguel_mensal,
           m.taxa_juros_aa
      FROM public.vw_frota_custo_maquina c
      JOIN public.maquinas m ON m.id = c.maquina_id
 ), fixos AS (
    SELECT b.maquina_id,
           COALESCE((SELECT sum(d.valor) FROM public.frota_documentos d
                      WHERE d.maquina_id = b.maquina_id AND d.ativo AND d.valor > 0
                        AND d.validade >= (now() AT TIME ZONE 'America/Sao_Paulo')::date - 365), 0) AS documentos_ano,
           b.aluguel_mensal * 12 AS aluguel_ano,
           round(b.taxa_juros_aa / 100.0 * (COALESCE(b.valor_compra, 0) + COALESCE(b.valor_compra, 0) * b.residual_pct / 100.0) / 2.0, 2) AS juros_ano
      FROM base b
 ), pneus AS (
    SELECT p.maquina_id, sum(p.custo / NULLIF(p.vida_util_prevista, 0)) AS pneus_un
      FROM public.frota_pneus p WHERE p.status = 'EM_USO' AND p.custo > 0 AND p.vida_util_prevista > 0 GROUP BY p.maquina_id
 ), oper AS (
    SELECT a.maquina_id, sum(a.custo_operador) AS custo, sum(a.uso) AS uso
      FROM public.frota_apontamentos a
     WHERE a.data >= (now() AT TIME ZONE 'America/Sao_Paulo')::date - 365 GROUP BY a.maquina_id
 )
 SELECT b.maquina_id, b.tenant_id, b.fazenda_id, b.maquina_nome, b.usa_km, b.uso, b.dias_janela,
        round(b.combustivel / NULLIF(b.uso, 0), 2) AS combustivel_un,
        round(b.manutencao / NULLIF(b.uso, 0), 2) AS manutencao_un,
        round(COALESCE(b.depreciacao_por_unidade, 0), 2) AS depreciacao_un,
        round(COALESCE(p.pneus_un, 0), 4) AS pneus_un,
        f.documentos_ano, f.aluguel_ano, f.juros_ano,
        round(f.documentos_ano + f.aluguel_ano + f.juros_ano, 2) AS fixos_ano,
        round((f.documentos_ano + f.aluguel_ano + f.juros_ano) / NULLIF(b.uso * 365.0 / NULLIF(b.dias_janela, 0), 0), 2) AS fixos_un,
        round(COALESCE(o.custo / NULLIF(o.uso, 0), 0), 2) AS operador_un
   FROM base b JOIN fixos f ON f.maquina_id = b.maquina_id
   LEFT JOIN pneus p ON p.maquina_id = b.maquina_id
   LEFT JOIN oper o ON o.maquina_id = b.maquina_id;
