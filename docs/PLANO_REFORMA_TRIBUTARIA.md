# Plano de adequação à Reforma Tributária — Tauze ERP (C:\Saas)

> Escopo: somente este projeto. Enquadramento legal baseado em conhecimento geral
> (EC 132/2023, LC 214/2025), **não verificado na legislação**: cada regra de negócio abaixo
> deve ser confirmada com o contador antes de ir para produção.

## 1. Situação atual (levantada no código)

| Tema | Estado hoje |
|---|---|
| Funrural/SENAR/RAT (produtor rural PF) | Calculado no servidor, 3 títulos (migrations 20261212110000 e 20261214120000). **Não é afetado pela reforma.** |
| ISS, IRRF, CSLL, PIS, COFINS, INSS em nota de serviço | Campos digitados à mão (`EntryInvoiceForm`, `OutputInvoiceForm`), sem cálculo |
| ICMS, IPI, ST em nota de mercadoria | Sem cálculo; o importador de XML lê só totais, frete, desconto e duplicatas |
| KPI "Créditos Fiscais (Est.)" | `totalValor * 0.12` em `src/pages/Purchasing/EntryInvoice.tsx:233` |
| Produto | NCM, CEST e origem; sem CST/CSOSN/cClassTrib |
| Nota de saída | CFOP e natureza; emissão SEFAZ ainda não implementada |
| CBS / IBS / IS | **Inexistente** |

## 2. Calendário a considerar (a confirmar)

- 2026: ano de teste; CBS 0,9% e IBS 0,1% informativos na NF-e.
- 2027: CBS substitui PIS/Cofins; Imposto Seletivo começa.
- 2029–2032: ICMS/ISS reduzem gradualmente, IBS cresce.
- 2033: ICMS e ISS extintos.

## 3. Fases propostas

### Fase 1 — Ler e guardar os impostos reais da NF-e de entrada
- `parseNFeXML.ts`: ler por item e no total `vICMS`, `vIPI`, `vPIS`, `vCOFINS`, `vST` e os grupos
  novos `IBSCBS` / `IBSCBSTot` (CST, cClassTrib, base, alíquotas, valores).
- Migration: colunas de impostos em `notas_entrada` e `itens_nota_entrada` (nullable; nota sem XML fica sem valor).
- RPC `rpc_registrar_nota_entrada`: gravar os valores (sem alterar custo do estoque).
- KPI "Créditos Fiscais": somar valores reais; "sem dado" para nota lançada à mão (fim do 12% fixo).
- Validação: XML real com e sem grupo IBSCBS; nota manual; limpeza dos dados ZZ.
- Risco: baixo. Notas antigas não terão valor (XML original não foi guardado).

### Fase 2 — Cadastro fiscal do produto
- Campos: CST/CSOSN, cClassTrib (IBS/CBS), indicador de produto agropecuário/cesta básica/insumo.
- Pré-preenchimento por NCM onde houver regra (insumos agropecuários, vacinas, rações).
- Alerta no produto sem classificação fiscal.
- Depende de definição do contador sobre quais NCMs do agro têm redução/alíquota zero.

### Fase 3 — Crédito na compra
- Regra de crédito do adquirente (CBS/IBS destacados) e crédito presumido na compra de
  produtor rural PF **(regra a confirmar com o contador)**.
- Relatório mensal de créditos apurados por nota/fornecedor.
- Retenções de PIS/Cofins/ISS: marcar campos como "legado" a partir de 2027 e tratar o que
  substituí-los (CBS/IBS retido, se aplicável).

### Fase 4 — Nota de saída
- Só depois de existir emissão SEFAZ (pendência atual): grupos IBSCBS, cálculo e destaque,
  CST/cClassTrib vindos do produto, totais da nota.
- Necessário provedor de emissão e certificado digital.

## 4. Decisões necessárias do dono / contador
1. Regime tributário das empresas dos clientes (Simples, presumido, real, produtor rural) — muda cálculo e crédito.
2. Regras do crédito presumido na compra de produtor rural PF e dos NCMs do agro com redução.
3. Calendário de obrigatoriedade que o produto vai suportar primeiro (2026 informativo ou já 2027).
4. Se o SaaS calcula os impostos ou apenas lê/armazena o que vem no XML (recomendado: começar lendo).

## 5. Ordem recomendada
Fase 1 → Fase 2 → Fase 3; Fase 4 só quando a emissão existir. A Fase 1 não depende de decisão
tributária e já corrige o KPI enganoso.
