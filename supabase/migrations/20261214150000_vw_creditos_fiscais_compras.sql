-- Reforma tributária, fase 3: base do relatório mensal de impostos destacados nas compras.
-- Uma linha por nota de entrada que tem XML com impostos (impostos_xml). Os valores são o que o
-- fornecedor destacou, NÃO o crédito apurado: o direito ao crédito (ICMS, IPI, PIS/Cofins, CBS/IBS)
-- depende do regime da empresa e é decisão do contador. A coluna produtor_rural_pf sinaliza compra
-- de produtor rural pessoa física, que pode gerar crédito presumido (regra a confirmar).
-- security_invoker: respeita o RLS de notas_entrada e parceiros de quem consulta.
create or replace view public.vw_creditos_fiscais_compras
with (security_invoker = true) as
select
  n.tenant_id,
  n.id as nota_id,
  n.numero_nota,
  n.fornecedor_id,
  p.nome as fornecedor,
  n.data_entrada,
  date_trunc('month', n.data_entrada)::date as mes,
  n.valor_total,
  coalesce((n.impostos_xml->>'vICMS')::numeric, 0) as vl_icms,
  coalesce((n.impostos_xml->>'vST')::numeric, 0) as vl_st,
  coalesce((n.impostos_xml->>'vIPI')::numeric, 0) as vl_ipi,
  coalesce((n.impostos_xml->>'vPIS')::numeric, 0) as vl_pis,
  coalesce((n.impostos_xml->>'vCOFINS')::numeric, 0) as vl_cofins,
  coalesce((n.impostos_xml->>'vCBS')::numeric, 0) as vl_cbs,
  coalesce((n.impostos_xml->>'vIBS')::numeric, 0) as vl_ibs,
  coalesce((n.impostos_xml->>'vICMS')::numeric, 0) + coalesce((n.impostos_xml->>'vIPI')::numeric, 0)
    + coalesce((n.impostos_xml->>'vPIS')::numeric, 0) + coalesce((n.impostos_xml->>'vCOFINS')::numeric, 0)
    + coalesce((n.impostos_xml->>'vCBS')::numeric, 0) + coalesce((n.impostos_xml->>'vIBS')::numeric, 0)
    as total_destacado,
  (coalesce(p.produtor_rural, false) and p.tipo_pessoa = 'PF') as produtor_rural_pf
from public.notas_entrada n
left join public.parceiros p on p.id = n.fornecedor_id
where n.impostos_xml is not null;

grant select on public.vw_creditos_fiscais_compras to authenticated;
