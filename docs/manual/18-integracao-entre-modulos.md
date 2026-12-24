# Integração entre módulos

## A regra de ouro

**Cada fato é lançado uma vez, no lugar onde ele acontece.** O resto do sistema é atualizado sozinho. E o que nasceu em um módulo só se corrige ou desfaz **nele**.

Exemplo: a conta do veterinário nasce no manejo, em Sanidade. No Financeiro você paga essa conta, mas não muda o valor nem exclui. Para corrigir o valor, volte ao manejo. Em Contas a Pagar e Contas a Receber, a ação "Abrir origem" leva até lá.

## Mapa rápido: lancei isto, o que muda?

| Você lança                           | Rebanho                               | Estoque                | Financeiro                                     | Resultado (DRE)                              |
| ------------------------------------ | ------------------------------------- | ---------------------- | ---------------------------------------------- | -------------------------------------------- |
| Compra de gado                       | Animais "A chegar", com custo         | Não muda               | Contas do vendedor, frete, comissão e Funrural | Não é despesa: vira rebanho                  |
| Chegada da compra                    | Animais entram no rebanho             | Não muda               | Refaz parcelas abertas se o valor mudou        | Mortos na viagem entram como perda           |
| Nota de compra de produto            | Não muda                              | Entra, com custo médio | Contas a pagar e guias de imposto              | Só quando o produto for usado                |
| Entrada de estoque com conta a pagar | Não muda                              | Entra                  | Conta a pagar ligada à entrada                 | Só quando o produto for usado                |
| Trato                                | Custo no animal                       | Sai cada ingrediente   | Não muda                                       | Custo no mês do trato                        |
| Vacina ou remédio                    | Custo e carência no animal            | Sai a dose             | Conta do serviço, se houver                    | Custo no mês do manejo                       |
| Cobertura ou protocolo               | Fase e custo da matriz                | Sai sêmen ou hormônio  | Conta do serviço, se houver                    | Custo no mês                                 |
| Nascimento                           | Novo bezerro ligado à mãe             | Não muda               | Não muda                                       | Entra na variação do rebanho                 |
| Morte                                | Sai do rebanho                        | Não muda               | Indenização, se informada                      | Perda pelo custo de compra                   |
| Venda ou abate concluído             | Sai do rebanho                        | Não muda               | Conta a receber pelo estimado                  | Receita e custo do gado                      |
| Acerto do frigorífico                | Rendimento e peso de carcaça          | Não muda               | Corrige a conta a receber e cria a comissão    | Receita passa a ser a do acerto              |
| Transferência entre fazendas         | Muda de fazenda, com histórico        | Não muda               | Não muda                                       | Cada fazenda fica com o ganho dela           |
| Abastecimento da bomba da fazenda    | Custo, se a máquina trabalhou no lote | Sai diesel             | Não muda                                       | Custo da frota                               |
| Abastecimento em posto               | Igual ao anterior                     | Não muda               | Conta a pagar ou pagamento na hora             | Custo da frota                               |
| Hora de máquina em lote ou pasto     | Custo dos animais do lote ou pasto    | Não muda               | Não muda                                       | Já está no custo da frota: não conta de novo |
| Conta a pagar rateada por lote       | Custo do lote                         | Não muda               | A própria conta                                | Despesa no mês                               |
| Pagamento ou recebimento             | Não muda                              | Não muda               | Saldo do banco e fluxo de caixa                | Muda só no regime de caixa                   |

## Os caminhos completos

### Da compra ao abate

1. **Compra de gado**: os animais ficam "A chegar". Não contam no rebanho, na lotação nem no limite do plano. As contas a pagar já existem.
2. **Chegada**: informe data, peso e GTA, ou uma justificativa para a falta dela. Os animais entram no rebanho.
3. **Pastagem, trato, sanidade**: cada lançamento soma custo no animal que estava no lote **naquele dia**.
4. **Pesagem**: atualiza peso, ganho por dia, arrobas e a previsão de abate.
5. **Embarque**: o sistema confere a carência na data do embarque e recusa animal que ainda não pode ser abatido.
6. **Conclusão**: os animais saem do rebanho e nasce a conta a receber, pelo valor estimado.
7. **Acerto**: o valor real do frigorífico substitui o estimado, com Funrural, descontos e comissão.
8. **Recebimento**: o dinheiro entra no banco e no fluxo de caixa.

Onde ver o resultado: DRE, Resultado por Lote Vendido e ficha do animal.

### Da compra do insumo ao custo do animal

1. **Solicitação, cotação e pedido** só organizam. Não mexem em estoque nem em dinheiro.
2. **Recebimento** conta o que chegou de fato.
3. **Nota de entrada** põe o produto no estoque, recalcula o custo médio e cria as contas a pagar.
4. **Trato, manejo ou adubação** tira do estoque pelo custo médio da data e leva o valor ao animal ou ao pasto.
5. **DRE** mostra o custo no mês do uso, não no mês da compra.

Por isso a compra de ração não aparece como despesa no DRE. Ela aparece quando o gado come.

### Da cobertura ao bezerro

1. **Protocolo ou cobertura** tira sêmen e hormônio do estoque e soma no custo da matriz. O hormônio também vira manejo em Sanidade, com carência.
2. **Toque** muda a fase da matriz e calcula a previsão de parto.
3. **Parto** cria o bezerro com mãe, pai, raça, lote e peso.
4. **Desmama** grava a pesagem e pode mudar o bezerro de lote.

### Da máquina ao animal

1. Diesel, peça, serviço e depreciação formam o custo por hora da máquina.
2. O apontamento diz em que lote ou pasto ela trabalhou.
3. O custo vai para os animais que estavam no lote, ou que usarem o pasto, naquele período.

### Do mercado ao contrato

1. Preço da praça ou cotação informa o valor do rebanho no Início e o ponto de equilíbrio.
2. A oferta aceita preenche um contrato em Vendas.
3. O contrato recebe o volume entregue pelas notas e pelo acerto.
4. O ajuste diário da B3 pode virar conta a receber ou a pagar.

## Como desfazer

Desfaça **na ordem inversa** e **no módulo de origem**.

| O que desfazer               | Onde                              | O que precisa vir antes                                        |
| ---------------------------- | --------------------------------- | -------------------------------------------------------------- |
| Pagamento ou recebimento     | Financeiro, estornar a baixa      | Se veio da conciliação, a linha do extrato volta a ficar livre |
| Venda de gado concluída      | Embarques, estornar a conclusão   | Estornar o recebimento                                         |
| Compra de gado               | Compra de gado, cancelar          | Estornar as parcelas pagas                                     |
| Nota de entrada              | Compras, excluir a nota           | Estornar parcelas pagas. Produto já usado: fazer devolução     |
| Entrada de estoque com conta | Estoque, estornar a entrada       | Estornar o pagamento                                           |
| Trato                        | Nutrição, estornar o trato        | Nada                                                           |
| Manejo                       | Sanidade, excluir o manejo        | Com carência correndo, exige quem aprova                       |
| Morte                        | Ficha do animal, desfazer a baixa | Nada                                                           |
| Baixa de máquina             | Frota, desfazer a baixa           | Estornar o recebimento da venda                                |

**Não têm desfazer:** chegada da compra, devolução ao fornecedor, devolução de cliente e recebimento em troca (barter). Confira antes de confirmar.

## Mês fechado

Fechar o mês em Contabilidade trava, naquele mês, tudo o que mudaria o resultado: financeiro, estoque, compras, vendas, compra, venda e morte de gado. Animal nascido na fazenda, sem valor de compra, segue livre, porque não entra nessa conta.

- Para corrigir, reabra o mês com um motivo. O motivo fica registrado.
- Estorno feito depois do fechamento entra no mês em que foi feito, não no mês fechado.
- O fechamento do **rebanho** é separado. Ele trava pesagem, sanidade e reprodução do mês.

## Aprovações

Quando há regra de aprovação, o pedido de compra ou a conta espera a decisão. Quem lançou ou alterou o valor não aprova a própria mudança. A conta que espera aprovação não pode ser paga.

## Sem sinal

O que se lança no Modo Campo sem internet fica guardado no aparelho e sobe quando o sinal volta. Estoque, custo e carência só mudam **depois** de subir. Antes disso, quem está no escritório ainda não vê o lançamento.

## O que foi testado nas ligações

Na conta de teste, pelas telas, com gravação no banco real, em 24/12/2026:

| Ligação                                              | Conferido                        |
| ---------------------------------------------------- | -------------------------------- |
| Entrada de estoque → conta a pagar                   | Conta criada, custo médio certo  |
| Nota de compra → estoque → contas a pagar            | Quantidade, custo e título       |
| Pagamento parcial → saldo do banco → fluxo de caixa  | Saldo confere                    |
| Vermífugo → estoque → custo do animal                | Dose baixada                     |
| Dieta → trato → estoque → custo                      | Ingredientes baixados            |
| Pesagem → painel e evolução                          | Peso e ganho                     |
| Toque → fase da matriz                               | Prenha                           |
| Morte → rebanho → DRE                                | Rebanho e perda                  |
| Embarque → trânsito → chegada → acerto → recebimento | Título, valor do acerto e saldo  |
| Compra de gado → "A chegar" → chegada, com e sem GTA | Animais ativos, compra concluída |

Com cenário de banco, sempre desfeito no fim: transferência entre fazendas, mês fechado, custo do pasto e da máquina no animal, devolução ao fornecedor, aprovação de adiantamento a fornecedor, acesso limitado e o ano inteiro de uma fazenda (`supabase/tests/cenario_lote*.sql`).

**Não testado pelas telas:** Frota até o animal, contrato e ajuste da B3 até o Financeiro, e troca de produtos (barter). A conta de teste não tem esses módulos no plano.

O histórico completo está no [registro de testes](19-registro-de-testes.md).
