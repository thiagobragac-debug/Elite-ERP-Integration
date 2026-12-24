# Mercado

## O que faz

Ajuda a decidir quando e para quem vender. Mostra o histórico de preços, o preço da sua praça, o ponto de equilíbrio de cada lote, as ofertas dos compradores e os alertas de preço. Também serve para calcular e controlar a proteção de preço na bolsa. O sistema mostra as contas. A decisão de vender é sua.

Telas do módulo:

| Menu                          | Endereço              | Para que serve                                                          |
| ----------------------------- | --------------------- | ----------------------------------------------------------------------- |
| Mercado > Cotações            | /mercado/indicadores  | Preços, preço da praça, ponto de equilíbrio, relação de troca e alertas |
| Mercado > Gráficos e médias   | /mercado/analise      | Gráfico com médias, bandas e relações                                   |
| Mercado > Sazonalidade        | /mercado/sazonalidade | Comparar anos e ver os meses mais caros                                 |
| Mercado > Ofertas por praça   | /mercado/ofertas      | Registrar e comparar ofertas                                            |
| Mercado > Calculadora de Base | /mercado/b3           | Calcular a proteção e controlar posições na B3                          |

No topo, a tela Cotações tem o título "Painel" e a tela Ofertas por praça tem o título "Preços dos compradores".

Quem tem acesso:

- **Ver:** permissão de leitura em Mercado.
- **Lançar preço, oferta, praça e alerta:** gravação em Mercado.
- **Excluir:** exclusão em Mercado.
- **Ponto de equilíbrio:** só aparece para quem também vê o Financeiro, porque mostra custos.
- **Posições na B3:** gravação em Mercado ou em pedidos de Vendas.
- **Fechar negócio:** gravação em pedidos de Vendas.
- **Plano:** precisa ter o módulo **Mercado**. O plano pode incluir só algumas telas.

## Antes de começar

- Escolha a **fazenda** no alto da tela. O preço da praça é de cada fazenda.
- Informe a **praça e a base** da fazenda. Sem isso, o sistema usa o preço de São Paulo.
- Mantenha **pesagens e custos** em dia para o ponto de equilíbrio fazer sentido.
- Em Configurações > Bovinocultura, confira a despesa de venda, o custo fixo por cabeça/dia, o rendimento de carcaça e a taxa de desconto para venda a prazo.

### De onde vêm os preços

- **Indicador automático:** boi gordo, bezerro MS, bezerro SP e milho. A fonte aparece no rodapé da tela.
- **Seus preços:** os que a equipe lança em "Minhas cotações" e em "Outros preços (você digita)".

A coleta automática pode ser desligada por quem administra a plataforma. Nesse caso a tela avisa e os gráficos e alertas passam a usar os preços da sua equipe.

## Como usar

### Consultar as cotações

1. Abra **Mercado > Cotações**.
2. Escolha o indicador.
3. Se a coleta estiver ligada, escolha entre o indicador e **Minhas cotações**.
4. Escolha o período: 30D, 90D, 6M, 1Y ou Tudo.

Os cartões mostram a última cotação com a data, a máxima, a mínima e a média do período. A variação compara o primeiro com o último preço do período.

A tela avisa quando a cotação esperada ainda não entrou e quando ela tem mais de 5 dias. Trecho sem preço aparece vazio no gráfico, marcado como "sem coleta". As médias contam só os dias com preço.

**Exportar** gera CSV, Excel ou PDF.

### Informar a praça e a base

1. Em Cotações, no quadro **Preço da sua praça**, clique em **Informar praça e base**.
2. Informe a cidade ou região e o estado.
3. Em **Base (R$/@)**, digite quanto a sua praça paga a mais (+) ou a menos (-) que São Paulo. Exemplo: -18,00.
4. Clique em **Salvar**.

A base precisa ficar entre -200 e +200. Se houver vendas de machos concluídas nos últimos 12 meses, a tela pode sugerir a diferença média. Clique em **Usar esse valor** para aceitar.

### Lançar suas cotações

1. No quadro **Minhas cotações**, escolha o produto e o dia.
2. Digite o preço e escolha para qual fazenda ele vale.
3. Clique em **Salvar preço**.

Lançar de novo no mesmo dia, produto e fazenda troca o preço anterior. O sistema recusa data futura e preço fora do esperado. Isso pega vírgula esquecida.

### Importar uma planilha de preços

1. Clique em **Importar planilha** e escolha um arquivo .xlsx ou .csv. Arquivo .xls antigo não abre.
2. A primeira linha precisa ter os títulos. São dois formatos aceitos:
   - data, indicador, valor;
   - data, boi gordo, bezerro ms, bezerro sp, milho.
3. Confira a prévia. Ela diz quantos preços estão prontos e mostra a linha e o motivo de cada recusado.
4. Clique em **Gravar**.

Escreva o estado no bezerro (MS ou SP). Só "bezerro" é recusado.

### Lançar outros preços

No quadro **Outros preços (você digita)**, lance vaca gorda, boi magro, farelo de soja e dólar. É aceito um preço por produto e por dia. Para corrigir, exclua o último e lance de novo.

O mesmo quadro mostra números calculados dos seus dados: diesel dos abastecimentos dos últimos 30 dias e custo médio de milho e ração no estoque.

Esses preços não entram no ponto de equilíbrio e não aceitam alerta.

### Ver o ponto de equilíbrio de um lote

1. Em Cotações, vá ao quadro **Ponto de equilíbrio**. Também dá para chegar pelo botão **Venda projetada** na tela Lotes.
2. Escolha o lote ou **Fazenda inteira**. O lote mais pesado vem primeiro.
3. Confira a despesa de venda, o frete, a quebra no embarque e o custo fixo. O que você digita aqui vale só nesta tela.
4. Leia o custo por arroba, o que sobra depois das despesas e o preço mínimo para empatar.

A tela avisa quando há pesagem com mais de 60 dias, animal nunca pesado e animal sem custo ou sem peso, que fica fora da conta.

### Decidir entre vender agora ou segurar

1. No mesmo quadro, informe o **GMD (kg/dia)**, o **Custo/dia (R$)** e os **Dias**. O sistema sugere os dois primeiros quando há dados.
2. A tela mostra quanto cada dia a mais rende ou custa por cabeça e o preço a partir do qual compensa segurar.

A conta mantém o preço da arroba igual até o fim. Não é previsão.

### Acompanhar a relação de troca

O quadro **Relação de troca** mostra quantas arrobas de boi pagam um bezerro e compara com a média de 12 meses. Você pode mudar o peso do boi e do bezerro. Também mostra o ágio do bezerro, as sacas de milho e os litros de diesel que uma arroba compra.

### Criar um alerta de preço

1. Em Cotações, clique em **Alertas**.
2. Escolha o tipo:
   - **Preço do indicador**;
   - **Relação de troca (@ por bezerro)**;
   - **Base da praça (R$/@ sobre SP)**: precisa de uma cotação sua do boi gordo nos últimos 5 dias;
   - **Margem do lote (R$/@)**: precisa de lote com custo e peso, e de permissão para ver custos.
3. Digite o valor alvo. A tela diz se o aviso será na alta ou na queda.
4. Clique em **Criar alerta**.
5. Para receber no navegador, clique em **Ativar** no mesmo quadro. Isso vale para o aparelho em uso.

O sistema recusa alvo igual à cotação de hoje ou já atingido, alerta repetido e quantidade acima do limite do plano (o padrão é 20 ativos).

O alerta avisa uma vez e vai para **Atingidos recentemente**. Clique em **Reativar** para voltar a avisar. O aviso aparece nas notificações do sistema e em Vendas > Painel.

### Usar gráficos e médias

1. Abra **Mercado > Gráficos e médias**.
2. Escolha o indicador, ou a relação bezerro/boi ou boi/milho.
3. Escolha um ano ou informe as datas de início e fim.
4. Marque **Média 7 dias**, **Média 30 dias** ou **Bollinger (20d)**.

As bandas mostram a faixa em que o preço costuma andar. Média com pouco preço no período fica em branco. A **Volatilidade anual** mede o quanto o preço oscila.

### Comparar anos e ver a sazonalidade

1. Abra **Mercado > Sazonalidade** e escolha o indicador.
2. Clique nos anos que quer comparar. A tela já marca os 3 mais recentes.
3. Veja a tabela **Índice sazonal** abaixo do gráfico. Acima de 100, o mês costuma ser mais caro que a média do ano.

O índice precisa de pelo menos 3 anos completos, com preço em todos os meses. **Exportar índice (CSV)** baixa a tabela. É histórico, não previsão. A correção pela inflação está indisponível.

### Registrar uma oferta de comprador

1. Abra **Mercado > Ofertas por praça**.
2. Escolha o comprador cadastrado ou digite o nome.
3. Informe a praça, a categoria e o preço.
4. Preencha o que souber: padrão do animal, bonificação ou desconto, prazo, distância, escala de abate, validade e observação.
5. Desmarque "Preço livre da contribuição" se o comprador for descontar.
6. Clique em **Registrar oferta**.

Obrigatórios: comprador e preço. O prazo vai de 0 a 365 dias, a distância até 5.000 km e a escala até 180 dias. A validade não pode ser antes da data da oferta.

Use o nome da praça igual ao cadastrado na fazenda. Oferta de outra praça não entra no preço da sua.

### Comparar ofertas

1. Informe o **Frete (R$ por km)** e as **@ por carga**. **Salvar como padrão da empresa** guarda para todos.
2. Compare a coluna **À vista equivalente** e a coluna **Líquido na fazenda**.

O alto da tela mostra a melhor oferta vigente de boi gordo. A tabela do fim mostra quanto cada comprador ofereceu, em média, acima ou abaixo do indicador nos últimos 90 dias.

### Fechar negócio com um comprador

1. Na linha da oferta, clique em **Fechar negócio**.
2. O contrato abre em Vendas já preenchido com produto, preço, prazo e praça.
3. Complete e salve. Só então a oferta fica marcada como aceita.

Oferta de milho não tem esse botão. Se o comprador foi digitado à mão, escolha o cliente no contrato.

### Calcular a proteção na B3

1. Abra **Mercado > Calculadora de Base**.
2. Digite o código do contrato, o preço do futuro, as arrobas, o vencimento e quanto quer cobrir (50%, 70% ou 100%).
3. Digite a corretagem e a margem por contrato, dadas pela sua corretora.
4. Veja a base, o número de contratos, a margem total, o **Preço travado líquido** e os cenários.

O sistema não busca preço da B3. O preço do futuro é o que você digita.

### Registrar e acompanhar uma posição

1. Com a calculadora preenchida, clique em **Registrar posição na B3**.
2. No quadro **Posições na B3**, confira a data de entrada, a corretora e o lote protegido e confirme.
3. A cada dia, digite a data e o preço de ajuste e clique em **Lançar ajuste**.
4. Clique em **Lançar no Financeiro** para levar os ajustes: ganho vira conta a receber e perda vira conta a pagar.
5. Para fechar, digite o preço de saída e clique em **Encerrar a esse preço**.

É controle interno. Nenhuma ordem vai para a corretora. A posição não cria contrato de venda.

Regras:

- só dá para registrar posição vendida, com uma fazenda escolhida;
- os ajustes seguem a ordem das datas, um por dia, e não aceitam data futura;
- **Desfazer último** remove o ajuste e a conta em aberto dele. Se a conta já foi paga ou recebida, estorne antes no Financeiro;
- posição encerrada não reabre nem muda;
- lançar no Financeiro exige permissão de gravação no Financeiro.

Leve os ajustes ao Financeiro antes de encerrar. Veja o motivo em Limites e pendências.

O quadro **Proteção total** soma as posições na B3 e os hedges dos contratos de venda. Se você registrou a mesma operação nos dois lugares, ela conta duas vezes.

## Regras de cálculo

Os valores abaixo são inventados, só para mostrar a conta.

**Preço da sua praça.** O sistema usa o primeiro que encontrar:

1. sua cotação do boi gordo dos últimos 5 dias. A da fazenda vem antes da geral;
2. a média das ofertas vigentes de boi comum na praça, com bonificação e trazidas a valor à vista. Oferta sem validade vale 15 dias. Se houver oferta livre de retenção, só as livres entram;
3. o indicador de São Paulo mais a base da praça;
4. o indicador de São Paulo sem ajuste, com aviso.

**Valor à vista de uma oferta.** Preço ÷ (1 + taxa ao mês) elevado a (prazo ÷ 30). Exemplo: R$ 303 em 30 dias, a 1% ao mês, valem R$ 300 à vista.

**Frete por arroba.** Distância × R$ por km ÷ arrobas da carga. Exemplo: 400 km × R$ 8 ÷ 320 @ = R$ 10.

**Líquido na fazenda.** (Preço + bonificação, a valor à vista) − retenção − frete. A retenção usa o percentual da Configuração fiscal e só entra se a oferta não for livre dela.

**Arroba.** No ponto de equilíbrio, 1 @ = 15 kg de carcaça. Animal de 540 kg com rendimento de 52% dá 280,8 kg de carcaça, ou 18,72 @.

**Custo por arroba.** (Custo dos animais + perdas por morte + custo do confinamento) ÷ arrobas de carcaça. Vem dos lançamentos do lote.

**Sobra por arroba.** Preço × (1 − quebra) × (1 − despesa de venda) − frete. Exemplo: R$ 300, sem quebra, com 1,5% de despesa: R$ 295,50.

**Preço para empatar.** (Custo por arroba + frete) ÷ ((1 − despesa) × (1 − quebra)).

**Segurar o lote.** Ganho do dia em arrobas = GMD × rendimento ÷ 15. Resultado do dia = arrobas ganhas × sobra por arroba − custo do dia.

**Relação de troca.** Preço do bezerro ÷ preço da arroba. Exemplo: R$ 3.600 ÷ R$ 300 = 12 @ por bezerro.

**Índice sazonal.** Média do mês ÷ média do ano × 100, na média dos anos completos.

**Base.** Preço da praça − preço do futuro.

**Contratos para cobrir.** Arrobas × percentual ÷ 330, sempre arredondado para baixo. Exemplo: 1.500 @ a 100% dão 4 contratos, com 1.320 @ cobertas e 180 @ descobertas.

**Preço travado líquido.** Futuro + base − custos por arroba coberta.

**Ajuste da posição vendida.** (Preço anterior − preço do dia) × contratos × 330. Exemplo: 2 contratos, de R$ 320 para R$ 315: 5 × 660 = R$ 3.300 a receber.

**Resultado líquido da posição.** Soma dos ajustes − custo da operação.

## O que este módulo envia e recebe de outros

| Ação                                 | Módulo que muda                 | O que muda                          | Como desfazer                                       |
| ------------------------------------ | ------------------------------- | ----------------------------------- | --------------------------------------------------- |
| Fechar negócio                       | Vendas                          | Contrato preenchido e oferta aceita | Excluir o contrato, se ele ainda não tiver vínculos |
| Lançar ajuste no Financeiro          | Financeiro                      | Conta a receber ou a pagar          | Desfazer o último ajuste                            |
| Atingir um alerta                    | Notificações e painel de Vendas | Aviso                               | Reativar ou excluir o alerta                        |
| Mudar praça, base, cotação ou oferta | Painel do Início e Vendas       | Preço usado nas contas              | Corrigir o lançamento                               |
| Recebe do Rebanho                    | Ponto de equilíbrio             | Pesos, lotes e custos               | Corrigir no Rebanho                                 |
| Recebe de Romaneios                  | Sugestão de base                | Vendas de machos concluídas         | Corrigir o acerto                                   |
| Recebe de Máquinas                   | Frete de venda e diesel         | Médias calculadas                   | Corrigir o lançamento                               |
| Recebe do Estoque                    | Outros preços                   | Custo médio de milho e ração        | Corrigir no Estoque                                 |
| Recebe de Vendas                     | Proteção total                  | Hedges dos contratos                | Alterar no contrato                                 |

## O que foi testado

| Assunto                                               | Como foi conferido                  | Onde está a prova                                                                                                    | Situação    |
| ----------------------------------------------------- | ----------------------------------- | -------------------------------------------------------------------------------------------------------------------- | ----------- |
| Cotação própria, praça, ofertas na média e permissões | Cenário de banco                    | cenario_pct29_mercado.sql                                                                                            | Testado     |
| Preço da praça e valor à vista                        | Teste automático                    | precoPraca.test.ts                                                                                                   | Testado     |
| Bonificação e boi comum na média da praça             | Nunca testado                       | Não achei cenário                                                                                                    | Não testado |
| Importação de planilha                                | Teste automático                    | importarCotacoes.test.ts                                                                                             | Testado     |
| Outros preços digitados                               | Teste automático e cenário de banco | OutrosPrecosPanel.test.ts, cenario_pct36c_precos_manuais.sql                                                         | Testado     |
| Quais indicadores aceitam preço e alerta              | Cenário de banco                    | cenario_pct36_mer08_indicadores.sql                                                                                  | Testado     |
| Ponto de equilíbrio e segurar                         | Teste automático e cenário de banco | pontoEquilibrio.test.ts, cenario_pct29_mercado.sql                                                                   | Testado     |
| Relação de troca, ágio e diesel                       | Teste automático                    | marketIndicators.test.ts, marketIndicators.diesel.test.ts                                                            | Testado     |
| Médias, bandas, volatilidade e falhas na série        | Teste automático                    | serieCotacoes.test.ts                                                                                                | Testado     |
| Índice sazonal                                        | Teste automático                    | indiceSazonal.test.ts                                                                                                | Testado     |
| Alertas de base, margem e relação de troca            | Cenário de banco                    | cenario_pct36c_alerta_de_base.sql, cenario_pct36c_alerta_margem_lote.sql, cenario_pct36c_alerta_relacao_de_troca.sql | Testado     |
| Limite de alertas do plano                            | Cenário de banco                    | cenario_pct36c_alertas_limite_por_plano.sql                                                                          | Testado     |
| Ofertas: contas e gravação                            | Teste automático e cenário de banco | ofertasMercado.test.ts, cenario_pct36d_ofertas_comprador.sql                                                         | Testado     |
| Calculadora da B3                                     | Teste automático                    | hedge.test.ts                                                                                                        | Testado     |
| Posições, ajustes e encerramento                      | Cenário de banco                    | cenario_pct26_contrato_pedido_hedge.sql                                                                              | Testado     |
| Ajuste no Financeiro                                  | Cenário de banco                    | cenario_lote14_venda_e_financeiro.sql                                                                                | Testado     |
| Proteção total                                        | Teste automático                    | arrobasProtegidas.test.ts                                                                                            | Testado     |
| Hedge pelas telas                                     | Nunca testado                       | O levantamento registra que ficou de fora                                                                            | Não testado |
| Fechar negócio até salvar o contrato                  | Nunca testado                       | Sem registro                                                                                                         | Não testado |
| Aviso no navegador chegando ao aparelho               | Nunca testado                       | Sem registro                                                                                                         | Não testado |

## Limites e pendências

- **Encerramento da posição:** o botão para lançar no Financeiro só aparece enquanto a posição está aberta. O ajuste gerado no encerramento não tem botão na tela. Lance esse valor direto no Financeiro.
- **Encerrar no mesmo dia de um ajuste:** o sistema troca o ajuste daquele dia pelo do encerramento. Se ele já estava no Financeiro em aberto, a conta é apagada. Se já foi paga, o encerramento é recusado.
- Depois de reativado, o alerta espera o próximo preço lançado ou coletado para conferir.
- Com a coleta desligada, o alerta de relação de troca não é conferido quando você lança preço. Não achei outro ponto que faça isso.
- O alerta de margem usa os parâmetros da empresa. Quebra, frete e custo digitados na tela não contam. O rendimento é o padrão de 52%.
- A coluna **À vista equivalente** e a tabela por comprador não somam a bonificação. O **Líquido na fazenda** soma.
- A relação de troca é calculada de formas diferentes: em Cotações e Sazonalidade, só nos dias em que há os dois preços. Em Gráficos e médias, com o último preço anterior. Os números podem não bater.
- A sugestão de base aparece para quem vê o Financeiro e com a coleta automática ligada. Quem tem só Vendas ou Mercado pode não ver.
- A tela mostra as 10 últimas cotações lançadas e as 200 ofertas mais recentes.
- Só é possível registrar posição vendida de boi gordo.
- A correção do índice sazonal pela inflação está desligada: falta a série de inflação.
- Nada aqui é recomendação de investimento.

## Dúvidas comuns

**Por que o preço da minha praça é igual ao de São Paulo?**
Porque a base não foi informada e não há cotação sua nem oferta vigente. Clique em **Informar praça e base**.

**Registrei uma oferta e o preço da praça não mudou. Por quê?**
Confira se a praça tem o mesmo nome, se a categoria é boi gordo, se o padrão é comum e se a oferta está vigente. Uma cotação sua dos últimos 5 dias também vem antes das ofertas.

**A oferta mais alta é sempre a melhor?**
Não. Prazo, frete e desconto mudam o resultado. Compare o **Líquido na fazenda**.

**O ponto de equilíbrio não aparece. O que falta?**
Permissão para ver o Financeiro, ou animais com custo e peso.

**O alerta tocou e sumiu da lista. É normal?**
Sim. Ele avisa uma vez e fica em **Atingidos recentemente**. Clique em **Reativar**.

**O sistema compra ou vende contratos na bolsa?**
Não. Você opera com a sua corretora e registra aqui.

**Lancei minha cotação e o gráfico não mudou. Por quê?**
Com a coleta ligada, o gráfico mostra o indicador. Troque para **Minhas cotações**.
