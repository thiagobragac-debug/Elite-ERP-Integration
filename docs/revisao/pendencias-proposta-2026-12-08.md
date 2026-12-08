# Pendências da revisão da Bovinocultura — proposta (2026-12-08)

O que já está pronto e verificado está em `docs/revisao/pr-descricao.md`. Aqui ficam os 4 itens que
dependem de decisão antes de virar código, cada um com a recomendação.

## 1. Compra rápida

**Problema.** O assistente de compra (`PurchaseManagement/components/PurchaseForm.tsx`, 3 passos, ~3.700 linhas)
cobre tudo: negociação, frete, comissão, parcelas, grade de animais, quarentena, nota fiscal. Para o caso mais
comum no campo — "chegou um lote, preciso dar entrada hoje" — são muitos campos e cliques.

**Recomendação.** Um modo **"Entrada rápida de lote"** dentro do mesmo formulário (não uma tela paralela), que
reaproveita `validarCompra`, `gerarParcelasCompra`, `custoTotalAquisicao` e a RPC `rpc_concluir_compra_animais`.
Assim a regra de negócio continua num lugar só.

Tela única, com só o essencial:

| Campo | Observação |
| --- | --- |
| Fornecedor | busca/cadastro rápido que já existe |
| Data | padrão hoje |
| Nº de cabeças, sexo, categoria | distribui em brincos provisórios (`distribuirSexo`) |
| Peso médio ou total | alimenta o peso de entrada |
| Preço | **R$/@, R$/kg vivo ou R$/cabeça** (as 3 formas que o assistente já tem) |
| Lote de destino e pasto | só lotes que aceitam a categoria (`loteAceitaAnimais`) |
| Pagamento | à vista **ou** N parcelas; frete e comissão em "Mais opções" |

Regras que NÃO podem ser atalhadas: validação de duplicidade da nota, quarentena, status inicial, custo no
lote, geração de contas a pagar. O modo rápido só **pré-preenche padrões**; o salvar é o mesmo.

**Decisões suas:** (a) a entrada rápida deve exigir nota fiscal ou aceita "sem NF" com aviso? (b) brincos:
gerar provisórios (`PROV-0001`) e identificar depois pela pesagem? (c) o modo rápido fica para qualquer perfil
com permissão de compras ou só para quem já fecha compras hoje?

**Esforço.** Médio (≈1–2 dias com testes e conferência ao vivo). Risco: tocar em fluxo financeiro — por isso
a recomendação de reaproveitar o salvar, e validar com compra ZZ + limpeza.

## 2. Calendário sanitário

**Achado.** Já existe `sanidade.data_revisao` (próxima dose/revisão por evento), mas não há **calendário**:
nada diz "todo bezerro de 3 a 8 meses precisa de X".

**Por que não cravei o calendário oficial.** A obrigatoriedade varia por estado e mudou (aftosa saiu da
vacinação obrigatória em vários estados; brucelose é regra federal para bezerras; o PNIB vai ligar
identificação à vacinação). Datas erradas num sistema de rebanho são pior que ausência. A própria
`docs/conformidade-lgpd-lcdpr-sisbov.md` marca isso como incerto.

**Recomendação.** **Calendário configurável pelo veterinário da fazenda**, vindo vazio ou com 2–3 modelos
sugeridos que o usuário confirma. Modelo de dados:

`calendario_sanitario(tenant_id, nome, produto/tipo, categoria_alvo, idade_min_meses, idade_max_meses,
intervalo_dias, mes_campanha, obrigatoria, ativo)` + alerta "animais com vacina vencida/a vencer"
(cruza com `sanidade` por animal e tipo).

**Decisões suas:** (a) o veterinário/responsável técnico define o conteúdo inicial? Se me passar a lista
vigente do seu estado (ex.: IAGRO/MS, ADAB, IMA...), eu a cadastro como modelo. (b) o alerta bloqueia
alguma operação (ex.: venda sem brucelose) ou só avisa?

## 3. LGPD / SISBOV / PNIB

Está em `docs/conformidade-lgpd-lcdpr-sisbov.md`. O que é **viável e seguro** agora, sem depender de portaria:

1. Registro de consentimento e base legal no cadastro de pessoas (fornecedor, comprador, funcionário).
2. Exportação e exclusão/anonimização de dados pessoais por titular (RPC com auditoria).
3. Campo de identificação oficial do animal (SISBOV/PNIB) separado do brinco interno, com validação de formato
   **só depois** de conferir o formato definitivo no DOU.

Não vou implementar validação de número oficial nem cronograma do PNIB antes de você (ou o responsável
regulatório) confirmar o texto da portaria: é regra legal, não de produto.

**Decisão sua:** quer começar por (1) e (2), que não dependem de regra externa?

## 4. Fora do código

- Abrir o PR do branch `revisao/bovinocultura-2026-12-08` (o `gh` local não tem permissão): link manual em
  `docs/revisao/pr-descricao.md`. Falta atualizar a seção "Não verificado", que está desatualizada.
- `git push` da `main` local nunca foi feito: só com ordem sua.
- O plano `enterprise` é alterado por outro processo; o merge de módulos da Bovinocultura pode ser sobrescrito.
