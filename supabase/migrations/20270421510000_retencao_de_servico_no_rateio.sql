-- Nota de serviço: o custo é o valor bruto. A retenção (ISS, IRRF, INSS...) passa a ser rateável junto com
-- a parcela do fornecedor. Funrural fica de fora: na compra de gado o valor já está no custo do animal.

CREATE OR REPLACE VIEW public.vw_titulos_rateaveis WITH (security_invoker=true) AS
SELECT id,
    tenant_id,
    fazenda_id,
    lote_id,
    categoria_id,
    COALESCE(valor_original, valor_total) AS valor,
    fn_titulo_competencia(data_emissao, created_at) AS competencia
   FROM contas_pagar c
  WHERE ((upper(COALESCE(status, ''::text)) <> 'CANCELADO'::text) AND (compra_id IS NULL) AND (maquina_id IS NULL) AND (financiamento_id IS NULL) AND ((tipo_retencao IS NULL) OR ((tipo_retencao !~~ 'FUNRURAL%'::text) AND (nota_entrada_id IS NOT NULL))) AND (NOT (EXISTS ( SELECT 1
           FROM categorias_sistema k
          WHERE ((k.id = c.categoria_id) AND (lower(btrim(k.nome)) = 'compra de animais'::text))))) AND (NOT (EXISTS ( SELECT 1
           FROM abastecimentos a
          WHERE (a.conta_pagar_id = c.id)))) AND (NOT (EXISTS ( SELECT 1
           FROM manutencao_frota o
          WHERE (o.conta_pagar_id = c.id)))) AND (NOT (EXISTS ( SELECT 1
           FROM frota_fretes f
          WHERE (f.conta_pagar_id = c.id)))) AND (NOT (EXISTS ( SELECT 1
           FROM notas_entrada_itens i
          WHERE ((i.nota_id = c.nota_entrada_id) AND i.is_storable)))));
