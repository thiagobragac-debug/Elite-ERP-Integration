# Compra de gado

## O que faz

Registra a compra de animais do começo ao fim: fornecedor, nota, GTA, preço, parcelas, frete, comissão, Funrural, destino e brincos. Quando a compra é gravada, os animais já são criados no sistema com a situação "A chegar". Eles só passam a contar no rebanho quando a chegada é registrada. Na chegada o sistema confere a GTA, a quebra de peso e as mortes no transporte e, se foi combinado, refaz o valor da compra.

Tela do módulo:

| Menu                        | Endereço               | Para que serve                                                    |
| --------------------------- | ---------------------- | ----------------------------------------------------------------- |
| Rebanho > Compras & Entrada | /bovinocultura/compras | Registrar compra, embarque, chegada, identificação e cancelamento |

Quem tem acesso:

- **Perfil:** permissão de compras da Bovinocultura. Com leitura a pessoa vê a lista. Com gravação aparecem **Nova compra**, chegada, identificação e edição. O botão **Excluir** só aparece para quem tem permissão de exclusão.
- **Plano:** precisa ter o módulo de Bovinocultura. Se o plano do cliente lista telas uma a uma, a tela de compras acompanha o módulo.

## Antes de começar

- **Fazenda** cadastrada. É o destino dos animais.
- **Fornecedor** (vendedor do gado). Pode ser cadastrado dentro da própria compra.
- **Lote** ativo ou pendente na fazenda, se os animais já tiverem lote definido.
- **Pasto**, se você quiser colocar os animais no pasto na hora da chegada.
- **Configuração fiscal**, se a empresa for pessoa jurídica e retiver o Funrural do produtor.
- **Mês aberto.** Se o período estiver fechado, o sistema recusa a compra com data nele.
- **Vaga no plano.** O limite de animais do plano é conferido.

## Como usar

### Entender a lista de compras

No alto ficam quatro cartões:

- **Total Comprado:** cabeças compradas. Compra cancelada não entra.
- **Investimento Total:** valor do lote menos o desconto, mais o frete por conta do comprador e a comissão.
- **Lotes em Trânsito.**
- **Custo Médio / Cabeça.**

As abas são **Todos**, **Pendentes**, **Em Trânsito**, **Concluídos** e **Cancelados**. A busca aceita lote, nota ou fornecedor. **Filtros Avançados** separa por situação, fornecedor e período. A lista sai em Excel ou PDF.

Com uma fazenda escolhida no alto da tela, a lista mostra só as compras dela.

### Registrar uma compra rápida (uma tela só)

Use quando você tem poucos dados e quer gravar logo.

1. Em **Rebanho > Compras & Entrada**, clique em **Nova compra**.
2. Clique em **Compra rápida (uma tela só)**.
3. Preencha fornecedor, data, cabeças, peso, valor total, primeiro vencimento, categoria e **Quantos são machos**.
4. Escolha a fazenda (só aparece se houver mais de uma) e o lote.
5. Clique em **Registrar Compra**.

Detalhes que ajudam:

- O valor total digitado passa a ser "Valor fechado".
- Para boi, garrote e touro o sistema sugere todos machos. Para vaca e novilha, nenhum. Para bezerro o campo fica em branco e você informa.
- O botão **Mais detalhes** abre GTA, nota, preço por arroba, parcelas, frete, corretor e quarentena na mesma tela.
- **Voltar ao passo a passo** leva para o formulário completo sem perder o que foi digitado.

### Registrar uma compra completa

São quatro etapas. O botão **Avançar** confere os campos de cada uma. O painel "Custo Real do Lote" vai mostrando o custo por cabeça, por arroba e o peso médio.

#### Etapa 1. Documento e origem

1. Busque o **Fornecedor (Vendedor)**. É obrigatório. Se não existir, use **Cadastrar fornecedor** e informe nome, CPF ou CNPJ e telefone. Se o documento já estiver cadastrado, o sistema aproveita o cadastro que existe.
2. Se o vendedor é produtor rural pessoa física, marque a caixa correspondente. Ela é usada no Funrural.
3. Informe a **Data da Compra**. É obrigatória e não pode ser futura.
4. Informe, se tiver, a **Nota Fiscal (NF-e)**, o **Tipo de documento** (NF-e, Nota de produtor rural ou Sem nota), a **Série** e a **Chave de acesso**, que tem 44 números.
5. Informe a **Previsão de Chegada**.
6. Preencha os dados da **GTA**: número, série, emissão, validade, município e UF de origem. A GTA pode ficar para a chegada.
7. Se houve corretor ou leiloeiro, informe nome, CPF ou CNPJ e a **Comissão do Corretor (R$)**.

#### Etapa 2. Peso e financeiro

1. Informe a **Quantidade de Cabeças**. É obrigatória.
2. Informe o **Peso Total Balança (kg)** e a **Data da Pesagem**. O peso médio é calculado.
3. Escolha como o preço foi fechado: **Por @ viva** (padrão), **Por kg vivo**, **Por cabeça** ou **Valor fechado**. O valor total é calculado, menos no valor fechado, em que você digita.
4. Informe o **Desconto Negociado (R$)**, se houve.
5. Em **Acerto do valor na chegada**, escolha o peso que vale no pagamento:
   - **Peso de origem (balança do vendedor)**: o valor não muda na chegada.
   - **Peso de chegada (balança da fazenda)**: o valor é refeito com o peso da sua balança.
   - **Peso de origem com quebra combinada**: o valor sai com o desconto da quebra, até 15%.
     As duas últimas só valem para preço por arroba ou por kg.
6. Diga de quem é o prejuízo se morrer animal no transporte: do comprador ou do vendedor.
7. Confira a linha **Funrural/SENAR retido do produtor**, se aparecer. Para não reter, marque **Não reter nesta compra** e escreva o motivo, com pelo menos 5 letras.
8. Informe o **Valor do Frete (R$)**. Se o frete já foi lançado em Máquinas, o campo fica travado para não contar duas vezes.
9. Em **Integração Financeira**, escolha entre gerar uma nova fatura no Contas a Pagar ou usar uma nota já lançada. Na segunda opção é preciso escolher a nota de entrada do mesmo fornecedor.
10. Escolha a **Forma de Pagamento**: **À Vista**, **A Prazo (parcela única)**, **Entrada + Parcelas** ou **Troca de Gado**. A troca não gera conta a pagar.
11. Preencha primeiro vencimento, entrada, número de parcelas (1 a 120) e intervalo (30, 60, 90 ou 180 dias), conforme a forma escolhida.

#### Etapa 3. Destino e logística

1. Escolha a **Fazenda de Destino**. É obrigatória.
2. Em **Lote / Pasto de Destino**, escolha o lote. O campo lista lotes. O pasto é escolhido na chegada.
3. Informe **Categoria Predominante**, **Idade média (meses)**, **Raça Predominante** e **Finalidade / Aptidão**. A idade é sugerida pela categoria e vira a data de nascimento estimada.
4. Informe transportadora, motorista e placa. A placa aceita o padrão antigo e o novo.
5. Em **Frete por Conta**, escolha CIF (vendedor paga) ou FOB (você paga). No FOB com valor de frete, a transportadora é obrigatória.
6. Se o lote precisa de quarentena, marque a caixa e escolha 7, 14, 21 ou 30 dias.

#### Etapa 4. Entrada dos animais

Escolha uma forma:

- **Lote Fechado (Média):** o sistema cria brincos provisórios, começando por COMPRA. Informe quantos são machos, fêmeas e castrados. Machos mais fêmeas têm de somar as cabeças.
- **Digitação Rápida:** uma linha por animal, com brinco, chip, sexo e peso. O gerador cria a sequência a partir de prefixo, número inicial, dígitos e sufixo. Todas as linhas precisam de brinco e sexo. O peso aceito vai de 5 a 1.500 kg.

Clique em **Registrar Compra**.

#### O que o sistema grava

Tudo entra junto. Se uma parte falha, nada fica gravado.

- A compra, com situação **Pendente**.
- Um animal por cabeça, com situação "A chegar". Ele não conta no rebanho, na lotação, no trato nem no limite do plano. O brinco já fica reservado.
- A pesagem de entrada de cada animal, quando há peso.
- A nota de entrada, se você informou o número e escolheu gerar nova fatura.
- As contas a pagar do vendedor, do frete FOB, da comissão e do Funrural retido.
- O custo, a quantidade e o peso médio no lote de destino.

#### O que o sistema recusa

- Data da compra futura ou em mês fechado.
- GTA com validade anterior à emissão ou à chegada.
- Nota repetida para o mesmo fornecedor.
- Brinco ou chip repetido na lista ou já em uso na fazenda.
- Parcelas que não fecham com o valor da compra (diferença maior que R$ 0,05).
- Compra acima do limite de animais do plano.
- Perfil sem permissão de gravação.

Se a soma dos pesos individuais ficar mais de 10% longe do peso da balança, a tela pede confirmação, sem recusar.

### Registrar o embarque do vendedor

Este passo é opcional. Serve para acompanhar o caminhão.

1. Na linha da compra **Pendente**, clique em **Registrar embarque (Em Trânsito)**.
2. Confirme. A compra passa para **Em Trânsito**.

Os animais seguem "A chegar". Para desfazer, cancele a compra.

### Registrar a chegada de uma compra

1. Na linha da compra **Pendente** ou **Em Trânsito**, clique em **Registrar chegada (Concluir)**.
2. Confira a **Data da chegada**. Não pode ser futura nem anterior à compra.
3. Informe a **GTA dos animais**, se a compra ainda não tem. Se vieram sem GTA, marque **Os animais chegaram sem GTA** e escreva a justificativa, com pelo menos 10 letras. Ela fica gravada na compra.
4. Informe o **Peso na chegada**, total ou médio, só dos animais vivos. É opcional, mas passa a ser obrigatório se a compra foi fechada pelo peso de chegada.
5. Escolha o **Pasto de destino**, se quiser.
6. Marque os animais que morreram no transporte.
7. Confira o quadro **Acerto do valor na chegada**.
8. Clique em **Confirmar chegada**.

O que muda:

- A compra fica **Concluída**.
- Os animais vivos passam a ativos, ou a quarentena se você marcou essa opção na compra.
- Os mortos recebem baixa por morte na data da chegada. O custo deles é dividido entre os vivos.
- O peso de chegada é dividido entre os animais na proporção do peso de origem e vira o peso de entrada. O peso do vendedor fica guardado como peso de origem.
- A quebra de peso fica gravada na compra.
- Se o valor mudou, o sistema refaz as parcelas em aberto, o Funrural, o custo por animal, o custo do lote e a nota de entrada.

O sistema recusa a chegada se já foi pago mais do que o novo valor, ou se o Funrural já foi recolhido e o valor mudou.

A chegada não tem estorno. Confira a data, o peso e os mortos antes de confirmar. Depois de concluída, a única saída é excluir a compra, com as travas descritas abaixo.

### Identificar os animais (trocar brincos provisórios)

1. Na linha da compra, clique em **Identificar animais (trocar brincos provisórios)**.
2. Preencha **Brinco definitivo**, **Chip (RFID)**, **Sexo** e **Peso (kg)** de cada animal.
3. Se tiver uma planilha, importe um arquivo CSV ou TXT, ou cole as colunas nesta ordem: brinco, chip, sexo, peso. A coluna com o código provisório é opcional.
4. Clique em **Gravar identificações**.

O peso informado entra como pesagem do dia. O sistema recusa brinco repetido, brinco já em uso na fazenda, brinco que ainda começa por COMPRA e animal que já foi identificado. Se o brinco existe em outra fazenda, ele só avisa.

Você pode identificar uma parte agora e o resto depois.

### Corrigir uma compra

1. Clique em **Editar** na linha da compra.
2. Altere observações, transporte, GTA, origem, corretor, quarentena ou previsão de chegada.

Depois que os animais e as contas foram criados, quantidade, valores, nota e fornecedor ficam travados. Para mudar vencimento ou valor de uma parcela, vá em **Financeiro > Contas a Pagar**. Para mudar o resto, cancele a compra e registre de novo.

### Cancelar ou excluir uma compra

- **Cancelar compra** aparece em compra Pendente ou Em Trânsito. A compra fica no histórico como **Cancelada**.
- **Excluir** apaga a compra de vez.

Nos dois casos, saem as contas a pagar em aberto, os animais, as pesagens e os valores somados ao lote. Prefira cancelar: o histórico continua disponível.

O sistema recusa quando:

- algum animal já saiu do rebanho;
- algum animal já tem manejo, trato, reprodução, embarque ou pesagem além das de entrada e chegada;
- alguma parcela já foi paga. Estorne o pagamento no Financeiro primeiro;
- há adiantamento compensado. Estorne em **Financeiro > Adiantamentos**;
- o perfil não tem permissão de exclusão. Vale para cancelar e para excluir.

### Ver e imprimir a compra

Clique em **Ver detalhes / imprimir**. O painel mostra documento, valores, parcelas, transporte e animais. Use **Imprimir** para gerar a folha.

### Quarentena

Os animais que chegam com quarentena ficam separados até o fim do prazo. Quando o prazo vence, são liberados sozinhos, uma vez por dia de madrugada ou quando alguém com permissão de sanidade abre a tela de compras.

## Regras de cálculo

**Arroba da compra.** O gado comprado vivo usa arroba viva de 30 kg. A tela mostra "R$/@ viva". Não compare com a arroba de carcaça, que tem 15 kg.

**Valor por arroba viva.** Peso total ÷ 30 × preço. Exemplo: 3.000 kg ÷ 30 = 100 @. A R$ 360 a arroba, o lote custa R$ 36.000.

**Custo real.** Valor do lote − desconto + frete FOB + comissão. Exemplo: 36.000 − 500 + 1.500 + 360 = R$ 37.360. Para 10 cabeças, R$ 3.736 cada.

**Rateio entre animais.** Compra por arroba ou por kg, com peso de todos: cada animal recebe a parte do custo proporcional ao seu peso. Nos outros casos, o valor é dividido por igual.

**Quebra de peso.** (Peso de origem − peso de chegada) ÷ peso de origem. O esperado é de 2% a 8%. A tela avisa acima de 8% e pede confirmação se a perda ou o ganho passar de 10%.

**Valor pelo peso de chegada.** Preço por kg × peso médio dos vivos × cabeças compradas. Exemplo: 10 cabeças, 9 chegaram vivas com média de 291 kg, R$ 12 por kg: 12 × 291 × 10 = R$ 34.920. Se a morte é por conta do vendedor, contam só as 9: R$ 31.428.

**Valor com quebra combinada.** Preço por kg × peso de origem × (1 − quebra). Exemplo: 3.000 kg a R$ 12, quebra de 3%: 12 × 3.000 × 0,97 = R$ 34.920.

**Funrural e SENAR retidos.** Só entra quando a empresa é pessoa jurídica, a opção está ligada na Configuração fiscal e o vendedor é produtor rural pessoa física que não está marcado como "não retém". A base é o valor menos o desconto. O padrão é 1,3% de INSS e RAT mais 0,2% de SENAR. Exemplo: R$ 10.000 gera R$ 130 e R$ 20. O vendedor recebe R$ 9.850. As guias vencem no dia configurado do mês seguinte (padrão: dia 20).

**Idade sugerida.** Bezerro 8 meses, novilha e garrote 18, boi 30, vaca e touro 48.

## O que este módulo envia e recebe de outros

| Ação                          | Módulo que muda | O que muda                                                 | Como desfazer                                             |
| ----------------------------- | --------------- | ---------------------------------------------------------- | --------------------------------------------------------- |
| Registrar compra              | Rebanho         | Animais "A chegar", com origem e custo                     | Cancelar ou excluir a compra                              |
| Registrar compra              | Lotes           | Custo, quantidade, peso médio e fornecedor                 | Cancelar ou excluir a compra                              |
| Registrar compra              | Financeiro      | Contas a pagar do vendedor, frete, comissão e Funrural     | Cancelar a compra. Parcela paga: estornar antes           |
| Registrar compra com nota     | Compras e notas | Nota de entrada com as cabeças                             | Cancelar a compra remove a nota que ela criou             |
| Vincular nota já lançada      | Compras e notas | Liga a compra à nota, sem nova conta                       | Cancelar a compra mantém a nota                           |
| Confirmar chegada             | Rebanho         | Animais ativos ou em quarentena, pesagem, baixa dos mortos | Não há estorno da chegada                                 |
| Confirmar chegada             | Financeiro      | Parcelas abertas refeitas, se o valor mudou                | Não há estorno da chegada                                 |
| Confirmar chegada             | Pastos          | Animais no pasto escolhido                                 | Mudar de pasto                                            |
| Identificar animais           | Rebanho         | Brinco, chip, sexo e pesagem do dia                        | Corrigir na ficha do animal                               |
| Fim da quarentena             | Sanidade        | Animal volta a ativo                                       | Colocar em quarentena de novo                             |
| Recebe de Máquinas            | Compra          | Frete já lançado trava o campo de frete                    | Alterar em Máquinas > Máquinas & Equipamentos, aba Fretes |
| Recebe da Configuração fiscal | Compra          | Percentuais e vencimento do Funrural                       | Alterar a configuração                                    |

## O que foi testado

| Assunto                                                                     | Como foi conferido                  | Onde está a prova                                                                                      | Situação                           |
| --------------------------------------------------------------------------- | ----------------------------------- | ------------------------------------------------------------------------------------------------------ | ---------------------------------- |
| Compra rápida com poucos campos e números no padrão brasileiro              | Teste automático                    | PurchaseForm.rapida.test.tsx, compraRapida.test.ts                                                     | Testado                            |
| Preço por arroba, kg, cabeça e valor fechado; entrada de animais            | Teste automático                    | purchaseRules.test.ts, negociacaoEEntrada.test.ts                                                      | Testado                            |
| Funrural na compra                                                          | Teste automático e cenário de banco | funruralCompra.test.ts, cenario_pct25c_funrural_animais.sql                                            | Testado                            |
| Totais dos cartões                                                          | Teste automático                    | compraResumo.test.ts                                                                                   | Testado                            |
| Animal "A chegar" fora do rebanho e do plano                                | Cenário de banco e teste automático | cenario_lote7_compra_a_chegar.sql, travaStatusAChegar.test.ts                                          | Testado                            |
| Chegada com morto, quarentena e desfazer                                    | Cenário de banco                    | cenario_lote7_compra_a_chegar.sql                                                                      | Testado                            |
| Acerto pelo peso de chegada, quebra combinada e morte por conta do vendedor | Cenário de banco                    | cenario_pct18_compra_acerto_chegada.sql                                                                | Testado                            |
| Nota de entrada acompanha o novo valor                                      | Cenário de banco                    | cenario_pct25d_acerto_reajusta_nota.sql                                                                | Testado                            |
| Chegada sem GTA recusada; motivo curto recusado; justificativa gravada      | Cenário de banco                    | cenario_lote14_rebanho_e_estoque.sql                                                                   | Testado                            |
| Conferência das parcelas e proteção da compra                               | Cenário de banco                    | cenario_pct33o_compra_confere_e_protege.sql                                                            | Testado                            |
| Nota vinculada não é apagada ao cancelar                                    | Cenário de banco                    | cenario_pct33q_compra_nota_entrada.sql                                                                 | Testado                            |
| Troca de brincos                                                            | Teste automático e cenário de banco | IdentificarAnimaisModal.test.tsx, planilhaIdentificacao.test.ts, cenario_pct33r_identificar_compra.sql | Testado                            |
| Quarentena vencida libera sozinha                                           | Cenário de banco                    | cenario_pct33p_quarentena_job.sql                                                                      | Testado                            |
| Soma do custo dos animais fecha com o valor pago                            | Cenário de banco                    | cenario_lote14_ano_da_fazenda.sql                                                                      | Testado                            |
| Compra de 10 bois gravada pela tela                                         | Uso pelas telas na conta de teste   | docs/analise-2026-12-23/levantamento/05-testes-ao-vivo.md                                              | Testado antes das últimas mudanças |
| Compra rápida gravada pela tela                                             | Uso pelas telas na conta de teste   | docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md                                                      | Testado antes das últimas mudanças |
| Compra nova e chegada pelas telas atuais, com o banco atualizado            | Nunca testado                       | O plano registra como não testado                                                                      | Não testado                        |
| Importar arquivo de brincos pela tela, com arquivo real                     | Nunca testado                       | Sem registro                                                                                           | Não testado                        |
| Folha impressa da compra                                                    | Nunca testado                       | Sem registro                                                                                           | Não testado                        |

## Limites e pendências

- A chegada não tem estorno.
- A entrada por planilha dentro da compra ainda não existe. Use a digitação rápida, ou o lote fechado com identificação depois.
- A confirmação de peso fora da faixa na chegada acontece só na tela.
- Excluir uma compra que usou uma nota já lançada: a leitura do código indica que a nota também é apagada. O cancelamento preserva a nota. Use **Cancelar compra** nesse caso.
- O botão **Cancelar compra** aparece para quem só tem gravação, mas o servidor pede permissão de exclusão e recusa.
- O texto da quarentena na compra diz que os animais não entram em lote nesse período. Se você escolheu um lote de destino, ele já fica gravado nos animais desde a compra.
- O sistema calcula o Funrural igual para toda finalidade (cria, recria, engorda). A regra para casos especiais depende do contador.
- Os percentuais padrão do Funrural precisam ser conferidos pelo contador.
- O sistema não consulta a GTA no órgão de defesa sanitária nem a nota na Sefaz. Ele confere só o formato e as datas.

## Dúvidas comuns

**Comprei o gado e ele não aparece no rebanho. Por quê?**
Porque ainda não chegou. O animal fica "A chegar" até você clicar em **Registrar chegada (Concluir)**.

**Posso registrar a chegada sem ter registrado o embarque?**
Pode. A chegada funciona com a compra Pendente ou Em Trânsito.

**Os animais vieram sem GTA. O sistema trava?**
Não, desde que você marque a caixa e escreva a justificativa, com pelo menos 10 letras.

**O gado chegou mais leve. O valor muda?**
Só muda se a compra foi fechada pelo peso de chegada ou com quebra combinada, ou se houve morte por conta do vendedor. No peso de origem, o sistema registra a quebra e mantém o valor.

**Digitei o valor errado. Como corrijo?**
Com a compra ainda não concluída, use **Cancelar compra** e registre de novo. Para ajustar só uma parcela, use **Financeiro > Contas a Pagar**.

**Por que não consigo cancelar?**
Veja a mensagem. Em geral há parcela paga, animal com manejo ou falta de permissão de exclusão.

**Morreu um boi no caminhão. Onde lanço?**
Na própria chegada, marcando o animal. Não registre a morte antes: o sistema recusa baixa de animal que ainda não chegou.

**Já lancei a nota em Compras. Vai duplicar a conta?**
Não, se você escolher na compra a opção de nota já lançada e apontar a nota.
