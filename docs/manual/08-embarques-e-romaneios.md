# Embarques e romaneios

## O que faz

Cuida da saída do gado da fazenda. Você monta a carga, informa comprador e GTA, confirma a saída, registra a chegada e lança o acerto com o comprador. O sistema tira os animais do rebanho, gera a conta a receber, calcula o rendimento e guarda o histórico. Serve para três destinos: abate no frigorífico, venda de animal vivo e transferência.

Tela do módulo:

| Menu                            | Endereço                 | Para que serve                                                            |
| ------------------------------- | ------------------------ | ------------------------------------------------------------------------- |
| Rebanho > Embarques & Romaneios | /bovinocultura/romaneios | Montar embarque, acompanhar, concluir, acertar, estornar e ver rendimento |

Quem tem acesso:

- **Perfil:** permissão de romaneios da Bovinocultura. Gravação para embarcar, dar saída, concluir e acertar. Exclusão para cancelar e estornar.
- **Plano:** precisa ter o módulo de Bovinocultura com a tela de romaneios.
- Liberar embarque com pendência do calendário sanitário exige também gravação em Sanidade.
- O aviso de animal sem custo de origem só aparece para quem vê o Financeiro.

## Antes de começar

- Escolha **uma fazenda** no alto da tela. O botão **Novo embarque** não funciona com todas as fazendas ao mesmo tempo.
- Os animais precisam estar **ativos** na fazenda. Animal em quarentena ou "A chegar" não embarca.
- Tenha em mãos o número da **GTA** e os dados do comprador. O comprador pode ser cadastrado durante o embarque.
- Confira em **Configurações > Bovinocultura** o rendimento de carcaça, a quebra no embarque, o peso mínimo de abate e a capacidade dos caminhões. Eles entram nas contas e nos avisos.
- Confira na **Configuração fiscal** a base do Funrural na venda.
- Para ligar a venda a um contrato, ele precisa estar ativo e aprovado em **Vendas > Contratos & Hedge**.

## Como usar

### Entender a lista

Os cartões mostram **Total de Embarques**, **Animais Despachados**, **Valor Total Estimado** e **Embarques Pendentes**. O valor usa o acerto quando ele existe e a estimativa quando não existe.

As abas são **Todos Romaneios**, **Concluídos**, **Em Trânsito** e **Pendentes**. A busca aceita código, comprador, destino, GTA, nota, placa e motorista. Os filtros são por situação, data, número de animais e valor. A lista sai em Excel ou PDF.

A coluna de valor diz se ele é "estimado · sem acerto" ou "acertado" e mostra se já foi recebido.

O caminho de um romaneio é: **Pendente**, **Em Trânsito**, **Concluído**. Também pode ficar **Cancelado**.

### Montar um embarque

**Passo 1. Seleção de animais**

1. Clique em **Novo embarque**.
2. Escolha o destino da carga:
   - **Abate**: frigorífico, preço por arroba de carcaça.
   - **Venda**: animal vivo, preço por arroba viva.
   - **Transferência**: sem venda.
3. Busque pelo brinco ou use os filtros **Lote**, peso mínimo e máximo, **Sexo**, **Categoria** e **Ocultar em Carência**.
4. Clique nos animais ou em **Adicionar todos**. A lista mostra os 100 primeiros. Use os filtros para achar os demais.
5. Se pesou na saída, corrija o peso de cada animal. Aceita de 1 a 1.500 kg. Esse peso vale para a carga e não vira pesagem na ficha.
6. Clique em **CONTINUAR**.

No abate, **Adicionar todos** deixa de fora o animal em carência. Se você mudar o destino para abate depois, os animais em carência saem da carga.

**Passo 2. Documentação e GTA**

1. Informe o **Nome do Comprador**. Se quiser, marque para salvar no cadastro de clientes.
2. Informe CPF ou CNPJ. O sistema confere os dígitos.
3. Informe **Destino / Propriedade**. Na transferência, escolha a **Fazenda de destino** do grupo ou a opção de propriedade de terceiro, com município e UF.
4. Informe o **Nº GTA**, que é obrigatório, a série e a validade.
5. Informe nota de saída, placa, tipo de veículo e motorista, se tiver.
6. Informe a **Data do Embarque**.
7. Informe o preço. No abate é por arroba de carcaça. Na venda pode ser **Por @ viva**, **Por kg vivo**, **Por cabeça** ou **Valor fechado**. Se cada categoria tem preço próprio, marque **Preço diferente por categoria**.
8. Clique em **Confirmar embarque**. Se faltar algo, a tela diz o que falta.

O que o sistema grava:

- O romaneio, com código próprio e situação **Pendente**.
- Os animais ficam "em embarque" e saem da lista de disponíveis.
- O peso de embarque de cada animal.
- O valor estimado. A conta a receber ainda não existe.

O que o sistema recusa ou pede para confirmar:

| Situação                                            | Abate                           | Venda viva                      | Transferência                   |
| --------------------------------------------------- | ------------------------------- | ------------------------------- | ------------------------------- |
| Animal em carência na data do embarque              | Recusa sempre                   | Avisa e pede confirmação        | Não bloqueia                    |
| Manejo obrigatório pendente no calendário sanitário | Trava, libera com justificativa | Trava, libera com justificativa | Trava, libera com justificativa |
| Animal sem peso                                     | Recusa                          | Recusa                          | Recusa                          |
| Animal com registro depois da data do embarque      | Recusa                          | Recusa                          | Recusa                          |
| GTA já usada em outro romaneio ativo                | Recusa                          | Recusa                          | Recusa                          |
| Brinco igual na fazenda de destino                  | Não se aplica                   | Não se aplica                   | Recusa                          |

Detalhes:

- A carência conta remédio e também a dieta ou suplemento. No caso da dieta, conta a partir do último dia em que o animal comeu o produto.
- Na venda viva em carência, a lista de animais fica gravada no romaneio e sai no PDF. A fazenda pode escolher bloquear, em **Configurações > Bovinocultura**.
- A justificativa sanitária precisa de pelo menos 10 letras e fica registrada na auditoria.
- A tela também avisa sobre capacidade do caminhão, peso mínimo de abate e pesagem com mais de 60 dias.

### Corrigir um embarque

1. Clique em **Editar dados do romaneio**.
2. Com o romaneio **Pendente**, você muda comprador, destino, data, GTA, nota, transporte e observações.
3. **Em Trânsito**, muda só nota, transporte e observações.

Animais, pesos e preço não mudam na edição. Para mudar, cancele o romaneio e monte de novo.

### Confirmar a saída

1. No romaneio Pendente, clique em **Confirmar Saída / Em Trânsito**.
2. Confirme.

Os animais passam a "em trânsito". Se nesse meio tempo surgiu pendência sanitária obrigatória, o sistema trava a saída.

### Registrar a chegada

1. No romaneio Em Trânsito, clique em **Confirmar Chegada e Concluir**.
2. Confira a **Data da chegada**. Não pode ser futura nem anterior ao embarque.
3. Informe o **Peso total na chegada (kg)**, se tiver. A tela mostra a quebra.
4. Marque os animais mortos no transporte.
5. Em abate e venda, confira o **Prazo para receber (dias)**. Vai de 0 a 720. O padrão é 30.
6. Escreva observações, se quiser, com até 300 letras.
7. Clique em **Confirmar conclusão**.

O que muda:

| Destino                             | Situação do animal                                | Financeiro                                    |
| ----------------------------------- | ------------------------------------------------- | --------------------------------------------- |
| Abate                               | Abatido, com data de saída                        | Conta a receber pelo valor estimado dos vivos |
| Venda                               | Vendido, com data de saída                        | Conta a receber pelo valor estimado dos vivos |
| Transferência para fazenda do grupo | Ativo na fazenda de destino, sem lote e sem pasto | Nada                                          |
| Transferência para terceiro         | Transferido, fora do rebanho                      | Nada                                          |

- Animal morto no transporte recebe baixa por morte e não entra na conta a receber.
- Na transferência para fazenda do grupo, o peso de chegada é dividido entre os animais e vira pesagem na fazenda de destino. Depois da chegada, coloque os animais em lote e pasto.
- Se um lote ficou vazio, o sistema oferece **Encerrar lote** e mostra a margem.

### Lançar o acerto da venda

O acerto troca a estimativa pelo que o comprador pagou de verdade. Vale para romaneio Concluído de abate ou venda.

1. Clique em **Lançar acerto da venda**.
2. Se esta venda cumpre um contrato, escolha em **Contrato que esta venda cumpre**. Só aparecem contratos ativos e aprovados do mesmo comprador. Se não, deixe **Venda fora de contrato**.
3. Escolha como o comprador pagou:
   - **@ de carcaça** (total do lote): peso de carcaça total e preço da arroba.
   - **Por categoria**: cabeças, kg de carcaça e preço de cada categoria. Todas as categorias da carga precisam entrar.
   - **Por animal**: kg de carcaça e preço de cada um. Você pode colar a planilha do frigorífico. Aceita acabamento, dentição, desconto e kg condenados com motivo.
   - **Kg vivo**, **Por cabeça** ou **Valor fechado**.
4. Informe bonificações e descontos. Use linhas com nome, para saber depois do que se trata.
5. Informe o Funrural/Senar retido, em percentual (0 a 10) ou em valor.
6. Informe as cabeças abatidas segundo o frigorífico. Se for diferente do que chegou vivo, escreva o motivo.
7. Informe a data do acerto e o vencimento.
8. Se vai receber parcelado, marque **Receber em entrada + parcelas**. Aceita até 60 parcelas, com intervalo de 1 a 365 dias.
9. Se há corretor, escolha em **Comissão do corretor**, informe o percentual, a base (bruto ou líquido) e quando vence.
10. Confira o resumo: valor bruto, bonificações, descontos, Funrural e **Líquido a receber**.
11. Clique em **Confirmar acerto**.

O que muda:

- A conta a receber passa para o valor líquido, com o vencimento ou as parcelas informadas.
- Cada animal recebe o seu valor de venda. A soma fecha com o líquido.
- A comissão vira conta a pagar.
- O volume entregue do contrato é atualizado.
- O rendimento real fica gravado.

O que o sistema recusa:

- rendimento fora de 35% a 70%. Em geral é sinal de peso errado;
- soma dos animais diferente do peso total;
- animal ou categoria faltando na lista;
- data do acerto futura ou anterior à chegada;
- líquido zero ou negativo;
- diferença de cabeças sem motivo, com pelo menos 5 letras;
- entrada maior ou igual ao líquido;
- acerto de venda que já teve recebimento. Estorne o recebimento no Financeiro antes.

Se o rendimento ficou abaixo do mínimo do contrato, a tela sugere um desconto. Você pode aplicar ou explicar nas observações por que não aplicou.

Se faltar custo de origem em algum animal, aparece o aviso de que a margem está alta demais. Informe o valor na ficha do animal, em Origem.

### Refazer o acerto

Clique em **Refazer acerto da venda** e grave de novo. O novo acerto substitui o anterior e as parcelas em aberto são refeitas. Se alguma parcela já foi recebida, estorne antes no Financeiro. Se a comissão já foi paga, ela não é recalculada.

### Emitir a nota de saída

A nota fica em **Vendas > Notas Fiscais de Saída**. Ela pode ser registrada no embarque, pelo valor estimado, ou depois do acerto. Se já existe nota do embarque e o acerto deu mais, o sistema oferece só o complemento. Se deu menos, fale com o contador. O passo a passo está no manual de Vendas.

### Estornar a conclusão

Use quando o romaneio foi concluído por engano.

1. No romaneio Concluído, clique em **Estornar conclusão (desfazer a venda)**.
2. Escreva o motivo, de 5 a 300 letras.
3. Clique em **Estornar conclusão**.

O romaneio volta a **Em Trânsito**. Os animais voltam para o lote de origem, sem pasto. A conta a receber e o acerto são apagados. Frete ligado ao romaneio não muda: o sistema só avisa.

É recusado quando:

- já houve recebimento ou adiantamento compensado;
- existe nota de saída ativa;
- na transferência, algum animal já foi colocado em lote ou pasto, movido ou baixado no destino;
- o mês do rebanho está fechado.

### Cancelar o romaneio

1. No romaneio Pendente ou Em Trânsito, clique em **Cancelar Romaneio**.
2. Escreva o motivo, de 5 a 300 letras, e confirme.

Os animais voltam a ativos e podem entrar em outro embarque. O número da GTA fica livre. Para cancelar um romaneio Concluído, estorne a conclusão primeiro.

### Ver o rendimento de abate

1. Clique em **Rendimento de abate**.
2. Escolha ver por fornecedor ou por lote.

O quadro mostra cabeças, peso e rendimento. A média é ponderada pelo peso. Na prática, entram os acertos feitos **por animal**, porque só eles gravam a carcaça de cada um.

### Baixar o PDF

Clique em **Baixar PDF**. O documento traz animais, transporte, GTA, chegada, acerto e a lista de animais em carência, quando houver.

## Regras de cálculo

**Duas arrobas.** Arroba viva tem 30 kg de peso vivo. Arroba de carcaça tem 15 kg de carcaça.

**Valor estimado no abate.** Peso vivo × (1 − quebra) × rendimento ÷ 15 × preço. Os padrões são quebra de 3% e rendimento de 52%, ajustáveis em Configurações. Exemplo com 10.000 kg e R$ 300 a arroba: 10.000 × 0,97 × 0,52 ÷ 15 = 336,27 @. Valor perto de R$ 100.880.

**Valor estimado na venda viva.** Peso ÷ 30 × preço da arroba viva. Exemplo: 9.000 kg ÷ 30 = 300 @ × R$ 280 = R$ 84.000. Por kg, por cabeça e valor fechado usam a conta direta.

**Rendimento real.** Carcaça ÷ peso de embarque × 100. Exemplo: 2.600 kg ÷ 5.000 kg = 52%.

**Valor bruto do acerto.** Kg de carcaça ÷ 15 × preço. Exemplo registrado no teste pelas telas: 208 kg ÷ 15 × R$ 300 = R$ 4.160,00. Com 1,63% de Funrural, o líquido é R$ 4.092,19.

**Líquido.** Bruto + bonificações − descontos − Funrural.

**Base do Funrural.** Segue a Configuração fiscal. O padrão é bruto mais bonificações. Também pode ser só o bruto, ou bruto mais bonificações menos descontos.

**Valor de cada animal.** No acerto por animal, usa a carcaça de cada um. Por categoria, divide o valor da categoria pelo peso de embarque. No total do lote, divide pelo peso de embarque. Por cabeça, divide por igual. Os centavos vão para o animal de maior valor.

**Mortos no transporte.** O valor estimado é reduzido na proporção dos vivos. Exemplo: R$ 100.000 com 1 morto em 20 vira R$ 95.000.

**Quebra na chegada.** (Peso de embarque − peso de chegada) ÷ peso de embarque. A tela avisa quando passa da quebra configurada mais 1 ponto.

**Carência.** O animal fica livre no dia seguinte ao último dia de carência. A conta usa a data do embarque, mesmo que o embarque seja lançado depois.

**Parcelas.** O líquido menos a entrada é dividido pelo número de parcelas. Os centavos ficam na última.

## O que este módulo envia e recebe de outros

| Ação                          | Módulo que muda | O que muda                                     | Como desfazer                       |
| ----------------------------- | --------------- | ---------------------------------------------- | ----------------------------------- |
| Confirmar embarque            | Rebanho         | Animais em embarque                            | Cancelar o romaneio                 |
| Confirmar saída               | Rebanho         | Animais em trânsito                            | Cancelar o romaneio                 |
| Concluir abate ou venda       | Rebanho e lotes | Baixa dos animais, com data e motivo           | Estornar a conclusão                |
| Concluir abate ou venda       | Financeiro      | Conta a receber pelo estimado                  | Estornar a conclusão                |
| Concluir transferência        | Rebanho         | Animais na outra fazenda e pesagem de chegada  | Estornar, se ainda sem lote e pasto |
| Lançar acerto                 | Financeiro      | Valor líquido, vencimento, parcelas e comissão | Refazer o acerto ou estornar        |
| Lançar acerto com contrato    | Vendas          | Volume entregue do contrato                    | Refazer o acerto sem o contrato     |
| Lançar acerto                 | Vendas          | Diferença a emitir na nota                     | Ver manual de Vendas                |
| Recebe de Sanidade            | Embarque        | Carência e pendências do calendário            | Regularizar o manejo                |
| Recebe de Nutrição            | Embarque        | Carência da dieta                              | Esperar o prazo                     |
| Recebe da Configuração fiscal | Acerto          | Base do Funrural                               | Alterar a configuração              |
| Recebe de Máquinas            | Romaneio        | Frete ligado, só para aviso                    | Alterar o frete em Máquinas         |

## O que foi testado

| Assunto                                                                                    | Como foi conferido                | Onde está a prova                                         | Situação    |
| ------------------------------------------------------------------------------------------ | --------------------------------- | --------------------------------------------------------- | ----------- |
| Contas do acerto: carcaça, kg vivo, cabeça, valor fechado, Funrural, limites               | Teste automático                  | acertoRomaneio.test.ts                                    | Testado     |
| Preço por categoria no embarque                                                            | Teste automático                  | romaneioPrecoCategoria.test.ts                            | Testado     |
| Rendimento ponderado pelo peso                                                             | Teste automático                  | rendimentoAbate.test.ts                                   | Testado     |
| Aviso da chegada em transferência (grupo e terceiro)                                       | Teste automático                  | RomaneioChegadaModal.test.tsx                             | Testado     |
| Acerto por categoria e por animal, divergência de cabeças, classificação                   | Cenário de banco                  | cenario_pct18_acerto_abate.sql                            | Testado     |
| Venda viva em carência: confirmar, gravar a lista, bloquear por configuração               | Cenário de banco                  | cenario_pct18_venda_viva_carencia.sql                     | Testado     |
| Carência de remédio no dia certo                                                           | Cenário de banco                  | cenario_san09c_embarque_carencia.sql                      | Testado     |
| Carência da dieta bloqueia o abate                                                         | Cenário de banco                  | cenario_lote14_rebanho_e_estoque.sql                      | Testado     |
| Abate lançado com data passada, ainda em carência, é recusado                              | Cenário de banco                  | cenario_lote14_ano_da_fazenda.sql                         | Testado     |
| Embarque antes da última pesagem é recusado                                                | Cenário de banco                  | cenario_lote14_ano_da_fazenda.sql                         | Testado     |
| Trava do calendário sanitário e liberação com justificativa                                | Cenário de banco                  | cenario_san09_embarque.sql                                | Testado     |
| Forma de preço gravada; situação e valor protegidos                                        | Cenário de banco                  | cenario_pct33n_romaneio_forma_preco_e_protecao.sql        | Testado     |
| Transferência: fazenda de destino, brinco repetido, terceiro não vira abate                | Cenário de banco                  | cenario_pct13_rebanho.sql                                 | Testado     |
| Peso de chegada na transferência vira pesagem                                              | Cenário de banco                  | cenario_pct33k_pesagem_chegada_transferencia.sql          | Testado     |
| Transferência no histórico das duas fazendas                                               | Cenário de banco                  | cenario_lote7_rebanho.sql                                 | Testado     |
| Estorno da venda, recusa com recebimento, mês fechado, morto no transporte                 | Cenário de banco                  | cenario_pct17_estornos.sql                                | Testado     |
| Estorno da transferência                                                                   | Cenário de banco                  | cenario_pct17b_pendencias.sql                             | Testado     |
| Contrato no acerto e nota no embarque com complemento                                      | Cenário de banco                  | cenario_lote14_venda_e_financeiro.sql                     | Testado     |
| Embarque, chegada, acerto e recebimento                                                    | Uso pelas telas na conta de teste | docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md         | Testado     |
| "Adicionar todos" pula carência; rendimento de 95% recusado; estorno recusado após receber | Uso pelas telas na conta de teste | docs/analise-2026-12-23/levantamento/05-testes-ao-vivo.md | Testado     |
| Acerto em entrada mais parcelas                                                            | Nunca testado                     | Não achei cenário nem registro                            | Não testado |
| Comissão do corretor no acerto                                                             | Nunca testado                     | Não achei cenário do romaneio                             | Não testado |
| Colar planilha real de frigorífico                                                         | Nunca testado                     | Sem registro                                              | Não testado |
| Conteúdo do PDF do romaneio                                                                | Nunca testado                     | Sem registro                                              | Não testado |

## Limites e pendências

- O sistema não emite a GTA nem a nota eletrônica. Você digita os números.
- A validade da GTA é informativa: não achei recusa de embarque por GTA vencida no servidor.
- A tela de rendimento diz que considera acertos "por categoria ou por animal". O acerto por categoria não grava a carcaça de cada animal e, pela leitura do código, não aparece nesse quadro.
- O filtro de valor usa sempre o valor estimado, mesmo quando a lista mostra o valor acertado.
- No resumo do embarque, a linha "@ × R$" só bate com o total quando o preço é por arroba. Por kg, por cabeça ou valor fechado, vale o total mostrado.
- Editar um romaneio não recalcula valor nem troca animais.
- Os pesos digitados no embarque não entram como pesagem na ficha.
- Os percentuais do Funrural devem ser confirmados com o contador.

## Dúvidas comuns

**O animal não aparece para embarcar. Por quê?**
Ele pode estar em quarentena, "A chegar", em outro romaneio ou em outra fazenda. Pode também estar escondido pelo filtro **Ocultar em Carência**, ou fora dos 100 primeiros da lista.

**Posso vender animal em carência?**
Para abate, não. Para venda de animal vivo, sim, com confirmação, a não ser que a fazenda tenha escolhido bloquear. O comprador precisa ser avisado do prazo.

**Quando a conta a receber aparece no Financeiro?**
Na chegada, pelo valor estimado. O acerto corrige o valor.

**O frigorífico pagou diferente do estimado. O que faço?**
Lance o acerto. Ele troca o valor da conta a receber e o valor de cada animal.

**Concluí o romaneio errado. Dá para voltar?**
Dá, com **Estornar conclusão**, se nada foi recebido e não há nota de saída ativa.

**O gado foi para outra fazenda minha. Entra como venda?**
Não. Use **Transferência** e escolha a fazenda de destino. Os animais continuam no rebanho, sem conta a receber.

**Um boi morreu no caminhão. Como lanço?**
Marque o animal na chegada. Ele recebe baixa por morte e sai do valor a receber.

**Preciso fazer um pedido de venda antes do embarque?**
Não. O embarque funciona sozinho.
