# Campo

## O que faz

O Campo é a parte do sistema feita para o celular, no curral e no pasto. Cada tela pede uma decisão por vez, o botão principal fica sempre no pé e tudo continua funcionando sem sinal. O que for lançado sem internet fica guardado no aparelho e sobe sozinho quando o sinal volta.

No **celular** e no **tablet**, o sistema já abre no Campo para quem pode lançar nele. A tela fica só com a lista do dia e os botões das tarefas, sem o menu e sem a barra de cima. No **computador**, o sistema abre como sempre, e **Campo** é uma linha do menu. Uma janela pequena no computador não muda isso: o que conta é a tela ser de toque.

**Só o Campo no computador:** no pé do início do Campo, toque em **"Usar só o Campo neste computador"**. Serve para uma operação (um dia de pesagem) ou para um terminal fixo no curral, na balança ou na cantina. O computador passa a abrir no Campo, em tela cheia, até alguém tocar em "Sistema completo". Num terminal usado por várias pessoas:

- entre com uma conta de perfil de campo (Capataz / Vaqueiro). "Sistema completo" continua na barra, e o que limita o acesso é o perfil, não o botão;
- o nome de quem está lançando aparece no pé do início, com **"Trocar de pessoa"**, que sai da conta para a outra pessoa entrar.

Com o Campo em tela cheia, a barra de baixo tem:

- **"Campo"**: volta ao início, com todas as tarefas.
- **"Pendências"**: o que ainda não subiu.
- **"Tela clara"** ou **"Tela escura"**: a clara se lê melhor no sol.
- **"Sistema completo"**: no celular e no tablet, abre o resto do sistema, com o menu. No computador, o menu volta e você continua no início do Campo. O aparelho lembra a escolha e passa a abrir assim. Para voltar a abrir no Campo, toque em "Campo" (no computador, em "Usar só o Campo neste computador").

Quem tem mais de uma fazenda escolhe a fazenda no início do Campo, acima dos botões.

No **tablet deitado** e no computador, as tarefas ficam à esquerda da que está aberta. Dá para trocar sem voltar ao início. Se houver algo preenchido e não registrado, o sistema pergunta antes de trocar. Girar o aparelho não apaga o que foi digitado. A tarefa ocupa a tela em duas metades: à esquerda, quem está sendo lançado e os números dele; à direita, o que se preenche e o botão. Na hora de escolher o animal, o lote ou o pasto, a lista fica à direita.

Em "Pesar", a lista mostra os animais que ainda faltam: tocar em um deles já abre o peso. O peso aparece em letra grande, para ler de longe, com o último peso, o ganho e o ganho por dia ao lado. Embaixo ficam os últimos lançados, cada um com "Corrigir" (até quatro, conforme a largura da tela). Com um peso digitado e ainda não salvo, "Corrigir" espera, para um toque sem querer não apagar o peso.

O início do Campo tem duas partes: **"O que fazer hoje"**, com o que falta fazer no dia, e **"Todas as tarefas"**, com os botões. No celular uma fica embaixo da outra; na tela larga, lado a lado.

As tarefas:

| Tarefa              | Endereço                        | Para que serve                               |
| ------------------- | ------------------------------- | -------------------------------------------- |
| "Pesar"             | `/rebanho/campo?tarefa=pesar`   | Pesagem de um animal por vez                 |
| "Vacinar ou tratar" | `/rebanho/campo?tarefa=tratar`  | Vacina, vermífugo ou tratamento              |
| "Mudar de lote"     | `/rebanho/campo?tarefa=apartar` | Troca de lote                                |
| "Mudar de pasto"    | `/rebanho/campo?tarefa=mover`   | Troca de pasto                               |
| "Nasceu"            | `/rebanho/campo?tarefa=nasceu`  | Parto e cadastro da cria                     |
| "Morreu"            | `/rebanho/campo?tarefa=morreu`  | Morte                                        |
| "Trato"             | `/rebanho/campo?tarefa=trato`   | Trato de um lote por vez                     |
| "Cocho"             | `/rebanho/campo?tarefa=cocho`   | Nota e sobra do cocho                        |
| "Abastecer"         | `/frota/campo?tarefa=abastecer` | Abastecimento (manual da Frota)              |
| "Uso e defeito"     | `/frota/campo?tarefa=maquina`   | Uso da máquina, aviso de defeito e checklist |

A tarefa tem o mesmo nome no menu, na busca e nesta tela.

Uma tarefa de curral fica fora do Campo, mas está neste manual: **"Sessão de curral"**, botão na tela **Rebanho > Sanidade**.

Quem tem acesso:

- Para abrir o Campo: permissão de ver Animais. Quem só lança nas máquinas (tratorista) vai direto às tarefas de máquina.
- Para cada tarefa aparecer: permissão de **lançar** naquele assunto. "Pesar" pede pesagem, "Vacinar ou tratar" pede sanidade, "Nasceu" e "Morreu" pedem animais, "Mudar de lote" pede lotes, "Mudar de pasto" pede pastos, "Trato" e "Cocho" pedem nutrição, "Abastecer" pede abastecimento e "Uso e defeito" pede apontamentos da frota. O que a pessoa não pode lançar não aparece.
- Perfis padrão que lançam no campo: Proprietário, Gerente da Fazenda, Capataz / Vaqueiro e Veterinário.
- Quem lança em animais e estoque, mas não vê financeiro, compras, comercial nem administração (caso do Capataz / Vaqueiro), entra no sistema **direto no Campo**.
- Plano: o Campo vem junto com o módulo Rebanho. Cada tarefa também depende de a tela do assunto estar no plano. Sem o módulo de máquinas, "Abastecer" e "Uso e defeito" não aparecem.

## Antes de começar

1. **Fazenda** escolhida, no menu ou no início do Campo. Sem fazenda aberta, a tela mostra "Nenhuma fazenda aberta".
2. **Animais** cadastrados, com brinco. Animal sem brinco, ou com brinco de um só caractere, não aparece na pesagem.
3. **Lotes** e **pastos** cadastrados.
4. **Produtos** com saldo em **depósito** da mesma fazenda, para vacina, remédio e ração.
5. **Dieta** ligada ao lote, para o trato e a nota de cocho.
6. Abrir o sistema com sinal antes de sair da sede, para os dados ficarem no aparelho (ver a primeira tarefa abaixo).

## Como usar

### O que fazer hoje

Ninguém preenche esta lista: ela sai do que já está no sistema, e a linha some quando o lançamento é feito. Tocar na linha abre a tarefa já com os animais ou os lotes dela. O que passou do dia fica no alto, em vermelho.

| Linha                      | Quando aparece                                                                                                                                                        | Quando sai                                |
| -------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------- |
| Vacina, vermífugo ou exame | O item do calendário sanitário venceu, está marcado para hoje ou nunca foi aplicado em animal que já devia ter recebido. Item de campanha só entra no mês da campanha | A dose é registrada em todos os animais   |
| "Perto de parir"           | Faltam até 7 dias para o parto previsto, ou a data passou há até 30 dias                                                                                              | O parto é lançado, ou a vaca recebe baixa |
| "Trato"                    | Lote tratado nos últimos 3 dias que ainda não recebeu todos os tratos de hoje. A conta usa o número de tratos do último dia                                           | Todos os tratos do dia são lançados       |
| "Cocho"                    | Lote que recebeu nota nos últimos dias e está sem a de hoje. Se a fazenda dá nota, os outros lotes confinados também entram                                           | A nota é dada                             |
| "Checklist"                | Máquina com checklist nos últimos 7 dias e sem o de hoje. Máquina quebrada, em manutenção ou inativa não entra                                                        | O checklist é feito                       |

- Fazenda que não usa cocho, checklist ou calendário sanitário não é cobrada disso.
- Cada pessoa vê só as linhas do que ela pode lançar.
- Aberta pela lista, a tarefa mostra só os animais daquela linha. **"Mostrar todos os animais"** abre os outros.
- Numa vacina do calendário, o produto já vem escolhido quando o item tem produto, e "É a dose de … do calendário" vem marcado. Desmarque se estiver aplicando outra coisa; assim a linha continua na lista.
- "Já feito hoje" conta tratos, notas, checklists e animais vacinados ou tratados.
- "Tudo feito por hoje" só aparece quando o sistema conferiu todos os assuntos. Se algum não respondeu, a tela diz "Não deu para conferir" e qual.
- Sem sinal, vale a cópia guardada no aparelho, com o dia e a hora dela, já descontado o que foi lançado nele. O que outra pessoa lançou em outro aparelho só aparece quando o sinal volta.

### Dados guardados no aparelho

Não há botão obrigatório. Com sinal, o sistema guarda sozinho os dados da fazenda aberta e renova a cópia a cada 4 horas, na virada do dia e quando o sinal volta.

Onde isso acontece: no celular e no tablet, para quem é do campo (Capataz / Vaqueiro) e em qualquer computador em que o Campo já foi aberto.

O que fica no aparelho: lotes, pastos, animais vivos, animais por lote para pesar, raças, produtos, depósitos, saldos, quadro do cocho do dia, listas da frota e a lista "O que fazer hoje".

Antes de sair da sede, abra **Campo** e confira a linha logo abaixo do título:

- "Pronto sem sinal, dados de HH:MM."
- "Guardando os dados neste aparelho…": espere terminar com o sistema aberto.
- "Faltou guardar uma parte": toque na linha para ver o que faltou. O sistema tenta de novo sozinho em 15 minutos.
- "Dados ainda não guardados no aparelho": abra o sistema num lugar com sinal.

Tocar na linha abre os detalhes e o botão **"Atualizar agora"**, para quem acabou de cadastrar algo e quer levar já. Ele some sem internet.

O sistema precisa ser aberto com sinal pelo menos uma vez no dia: fechado, ele não baixa nada. A cópia vale para a fazenda aberta. Sair da conta apaga a cópia. Enquanto houver lançamento esperando envio, a renovação automática espera ele subir.

### Saber se está com sinal

Na tela inicial, a linha abaixo do título diz "Sem sinal, usando dados de HH:MM". Dentro de uma tarefa, o aviso aparece no alto, à direita: "Sem sinal", "N guardados" ou "N recusados". Tocar nele abre as pendências de envio.

O sistema não confia no ícone do celular. Ele tenta falar com o servidor de verdade. Um Wi-Fi ligado sem internet conta como sem sinal.

O número de lançamentos esperando envio aparece também em **Pendências**, na barra de baixo.

### O que já vem preenchido

Cada tarefa mostra só o que muda de um lançamento para o outro. O resto fica resumido numa linha, como "Hoje, Rotação de Pastejo", com **"Mudar"** ao lado. Toque ali para trocar a data, o motivo, o depósito e os outros dados. Se faltar algo que só você sabe, os campos já aparecem abertos.

O aparelho lembra:

- **até o fim do dia:** o lote de "Pesar" e o produto de "Vacinar ou tratar", com dose, carência e frasco;
- **sempre:** o depósito do trato e, nas máquinas, o tanque, o combustível, a atividade, o lugar, o nome de quem lança e as últimas quatro máquinas usadas.

### Escolher os animais

Vale para "Vacinar ou tratar", "Mudar de lote", "Morreu" e "Nasceu".

1. No campo **"Digite o brinco ou leia o chip"**, digite parte do brinco ou passe o bastão. Com o brinco completo, ou o chip, Enter já escolhe, desde que só um animal tenha aquele número.
2. Se quiser, filtre por lote em "Todos os lotes".
3. Em "Morreu" e "Nasceu", tocar no animal já segue para a próxima tela.
4. Em "Vacinar ou tratar" e "Mudar de lote", marque quantos quiser. Com um lote filtrado, **"Marcar os N deste lote"** marca todos de uma vez. O pé da tela mostra quantos estão escolhidos: toque em **"Continuar"**.

A seta no alto volta para a escolha sem perder os marcados. Em "Vacinar ou tratar", o produto e a dose já preenchidos também continuam.

A lista mostra até 30 animais. Passando disso, aparece "Mostrando 30 de N. Digite o brinco para achar o seu."

Aparecem só animais ativos ou em quarentena da fazenda aberta. Animal com baixa ainda esperando sinal some da lista, para ninguém dar baixa duas vezes. Em "Mudar de lote", o animal em quarentena aparece apagado, com o motivo. Mudança de lote ainda esperando sinal já vale na lista.

Tocar duas vezes sem querer não escolhe nada na tela seguinte: o segundo toque é ignorado.

Sem sinal, a tela avisa "Sem sinal: usando a lista guardada em ...", com a data da cópia.

### Pesar

Onde: **Campo > "Pesar"**. Um animal por vez, e cada peso é gravado na hora.

1. Se quiser, escolha o lote. O alto da tela mostra "12 de 48 pesados".
2. Leia o chip ou digite o brinco e toque em **"Continuar"**. Aparecem raça, sexo, último peso e a data dele.
3. Digite o peso. A tela mostra a diferença e o ganho por dia. Com a balança ligada ao aparelho, o peso entra sozinho quando ela para.
4. Toque em **"Salvar e próximo"**. A tela já espera o próximo animal.

"Último lançado" mostra o que acabou de ser gravado, com **"Corrigir"** ao lado. Ler de novo um animal já pesado no dia mostra o peso dele e também permite corrigir. Um peso que já subiu só pode ser corrigido com sinal; um que ainda está no aparelho pode ser corrigido sem.

Animal de outro lote também pode ser pesado: a tela avisa de que lote ele é.

Em **"Ajustes"** ficam:

- a data e o tipo da pesagem;
- "Animais em jejum";
- "Apartar pelo peso": até 4 faixas, cada uma com o lote de destino. De 300 até menos de 400 kg para o Lote B, por exemplo. Ao salvar o peso, o animal muda de lote;
- a ligação com a balança.

Os ajustes valem até o fim do dia naquele aparelho, mesmo que a tela seja fechada.

O que recusa ou pergunta: data no futuro ou antes da entrada do animal, peso fora do esperado para a categoria e segundo peso no mesmo dia são recusados. Diferença acima de 30%, ou de 3 kg por dia, pede confirmação.

### Pesagem em massa

Onde: **Rebanho > Pesagens & GMD > "Pesagem em massa"**. Abre "Lançamento Rápido em Massa (Modo Curral)". Use para lançar muitos pesos de uma vez, importar planilha ou fazer a passada completa (vacina, castração e desmama junto com o peso).

**1. Prepare a sessão**

- "Filtrar Origem": todos os animais ativos ou um lote.
- "Método de Lançamento":
  - "Digitação Manual (Teclado)";
  - "Planilha de Manejo (CSV)", com "Exportar Modelo (CSV)" e "Importar Planilha (CSV)";
  - "Curral Smart (Balança / RFID)", com balança ligada ao aparelho e o campo "Bastão ou brinco:".
- "Data da Pesagem Padrão", "Observação Padrão (Opcional)" e "Tipo da pesagem" (Rotina, Entrada, Desmama, Sobreano, Saída).
- Marque "Em jejum (todos desta sessão)" se o gado passou a noite preso sem comer. Isso muda a conta do ganho.

**2. Digite os pesos**

- Coluna "Novo Peso": em quilos ou em arrobas. Enter ou seta para baixo vai para o próximo.
- A linha mostra o peso anterior, a diferença e o ganho por dia.
- Na mesma linha dá para informar "ECC (1 a 5)", "Apartar para", "Castrar" e "Desmamar".
- "Trocar brinco (perdeu ou estragou)" corrige o número de manejo ou o chip. Precisa de sinal.
- O que foi digitado fica guardado no aparelho a cada tecla. Se a tela fechar, ao voltar aparece "Recuperamos o que faltava salvar de ...".

**3. Se quiser, use "Nesta passada"**

- Apartação por peso: até 4 faixas, cada uma com o lote de destino. Exemplo: de 0 a 300 kg para o Lote A, de 300 a 400 kg para o Lote B. O boi de 300 kg vai para o B, porque o limite de cima não entra na faixa.
- "Manejo sanitário para todos os pesados": vacina ou remédio igual para todos.
- Método de castração (Cirúrgica, Burdizzo, Elastrador, Imunocastração).
- "Lote de desmama": para onde vão os bezerros desmamados.

**4. Salve**

O sistema grava nesta ordem: pesagens, manejo sanitário, castração, desmama e troca de lote. No fim aparece o "Resumo da passada", com o que entrou, o que ficou na fila e o que foi recusado. Se alguma parte falhou, a janela continua aberta.

O que o sistema recusa ou pergunta:

| Situação                                              | O que acontece                                              |
| ----------------------------------------------------- | ----------------------------------------------------------- |
| Data no futuro                                        | Recusa                                                      |
| Data antes da entrada do animal na fazenda            | Recusa, com o brinco                                        |
| Peso fora da faixa esperada para a categoria          | Recusa e mostra a faixa                                     |
| Variação acima de 30%, ou ganho acima de 3 kg por dia | Pede confirmação                                            |
| 30% ou mais dos animais perdendo peso                 | Pede confirmação (balança pode estar desregulada)           |
| Animal já pesado naquela data                         | "Animais já pesados nesta data": oferece "Salvar os demais" |
| Data mais antiga que a última pesagem                 | Aceita como "Histórica: não muda o peso atual"              |
| Desmama fora de 90 a 365 dias                         | Pede confirmação                                            |
| Desmama de animal sem data de nascimento              | Recusa                                                      |

Como corrigir: em **Rebanho > Pesagens & GMD**, use "Editar" ou "Excluir" na linha da pesagem.

### Vacinar ou tratar

Onde: **Campo > "Vacinar ou tratar"**.

1. Escolha os animais e toque em "Continuar".
2. "Produto do estoque" (obrigatório). O sistema tira do cadastro a descrição, o tipo (vacina, vermífugo ou tratamento) e a carência, e mostra tudo numa linha. O tipo é deduzido pelo nome e pela categoria do produto: confira, e toque em "Mudar" se não for aquele.
3. "Dose (ex.: 5 ml ou 1 ml/50 kg)" (obrigatória). A tela mostra quanto vai gastar no total.
4. Se o produto não tem carência no cadastro, o campo "Carência de abate (dias)" aparece na tela. Confira na bula.
5. Em "Mudar" ficam também o lote e a validade do frasco. Frasco vencido é recusado.
6. Toque em "Registrar em N animais". A tela volta para a escolha dos animais, no mesmo lote.

No animal seguinte, o produto, a dose e o frasco já vêm preenchidos até o fim do dia. Trocar o produto apaga a dose e o frasco do anterior.

O que grava: manejo realizado hoje, por via intramuscular, saída do estoque, custo em cada animal e prazo de carência.

Esta tela não aceita outra data nem outra via. Para manejo de outro dia, agendado, com veterinário ou conta a pagar, use **Rebanho > Sanidade**.

Como desfazer: na tela Sanidade, exclua o manejo. O produto volta ao estoque.

### Nasceu

Onde: **Campo > "Nasceu"**.

1. Em "Qual matriz pariu?", escolha a mãe. Aparecem fêmeas com 18 meses ou mais, as prenhas (que vêm primeiro) e as sem data de nascimento.
2. "O que nasceu?": toque em "Macho", "Fêmea" ou "Morta". Na cria morta, o sexo é opcional.
3. Opcional: "Peso em kg (se pesou)", de 1 a 90 kg, e "Brinco (se já tem)".
4. A linha "Hoje, sem ajuda no parto, uma cria" já vem pronta. Toque em "Mudar" se foi outro dia, se precisou de ajuda ou se nasceram gêmeos.
5. Toque em "Registrar nascimento".

O que grava:

- o parto na ficha da matriz, que deixa de constar como prenha;
- cada cria viva no rebanho, com mãe, raça, data e peso ao nascer;
- cria sem brinco recebe um número provisório, tirado do número da mãe.

O resultado do parto é "Natimorto" quando todas as crias nasceram mortas, "Distocia" quando houve ajuda e "Normal" nos outros casos.

O que recusa: data futura, peso fora de 1 a 90 kg, brinco repetido ou de outro animal da fazenda, e as regras de reprodução do servidor, como dois partos da mesma vaca com intervalo curto demais.

**Não sabe quem é a mãe?** Toque em "Não sei qual é a mãe: cadastrar só o bezerro". Abre o cadastro de animal. Nesse caso nenhuma vaca recebe o parto.

**Atenção:** a seta de voltar apaga o que foi digitado, sem perguntar.

Como corrigir: abra a ficha da matriz ou **Rebanho > Reprodução** e edite o parto. Mudar a data do parto muda também a data de nascimento da cria.

### Morreu

Onde: **Campo > "Morreu"**.

1. Toque no animal.
2. "Causa": toque em uma das nove. É obrigatória.
3. O dia já vem "Hoje". Em "Mudar" ficam o dia, "Peso estimado (kg)", "Indenização (R$)", "Nº do laudo ou B.O." e "Observação". O laudo é obrigatório se houver indenização.
4. Toque em "Registrar morte".

Roubo, abate interno e doação são registrados na tela **Rebanho > Animais**, em "Registrar baixa". Há um atalho em "Mudar".

O animal sai do rebanho, do lote e do pasto. O custo dele vira perda do lote.

O que recusa: data futura e data antes do nascimento ou do último registro do animal.

Como desfazer: abra a ficha do animal e use "Desfazer baixa", com o motivo. O animal volta para o lote e o pasto de antes, se eles ainda aceitarem.

### Mudar de lote

Onde: **Campo > "Mudar de lote"**.

1. Escolha os animais e toque em "Continuar".
2. "Para qual lote?": toque no lote. O lote onde todos já estão aparece apagado.
3. Toque em "Mudar N animais para ...". A tela volta para a escolha dos animais.

Grava hoje, com o motivo "Apartação no Modo Campo". Os animais vão também para o pasto do lote de destino.

O que recusa: lote de outra fazenda, lote cheio, sexo que o lote não aceita, lote que exige brinco eletrônico, animal em quarentena. Se todos já estão no lote, avisa "Os animais escolhidos já estão nesse lote." Quando os animais vêm de lotes diferentes e só parte é aceita, a tela diz quantos foram, e os outros continuam escolhidos.

Como desfazer: na ficha do animal, "Estornar mov. de lote". O pasto não volta sozinho: confira.

### Mudar de pasto

Onde: **Campo > "Mudar de pasto"**.

1. "De qual pasto eles saem?": toque no pasto. Só aparecem os que têm animais, com o número de cabeças.
2. "Para qual pasto vão?": toque no destino. Pasto em reforma ou em carência aparece apagado, com o motivo ao lado.
3. "Quem vai?": já vem "Todos". Dá para escolher um lote ou "Escolher animais".
4. A linha embaixo já traz hoje, "Rotação de Pastejo" e, se o pasto de origem for ficar vazio, que ele fica em descanso. Em "Mudar" dá para trocar o dia, o motivo e o descanso, e anotar a altura do capim em centímetros.
5. Toque em "Mudar N animais".

Regras:

- Pasto em descanso: a tela avisa. Ao receber os animais, ele passa a "Em Pastejo".
- Acima da capacidade: a tela avisa quantas UA o pasto vai ter e quantas comporta. Não impede.
- Indo o lote inteiro, e só ele, o pasto do cadastro do lote também muda.
- Só aparecem pastos da mesma fazenda. De uma fazenda para outra, use a tela **Rebanho > Pastos**.

**Sem sinal:** a troca fica guardada e a lista já mostra os animais no pasto novo. Reforma, carência e lotação são conferidas pela última cópia guardada no aparelho.

### Trato

Onde: **Campo > "Trato"**.

1. "Qual lote?": toque no lote. Ao lado do nome aparece qual trato é o próximo e os quilos previstos.
2. "Quilos no cocho": digite o que foi para o cocho. Se foi o previsto, não digite nada: o botão já diz "Lançar 210 kg (previsto)".
3. A dieta e o depósito ficam na linha embaixo. A dieta é a do lote, pelo plano do confinamento ou, sem plano, pelo último trato. O depósito é o último usado no aparelho. Em "Mudar" ficam também os tratos por dia e a observação.
4. Toque no botão do pé. A tela volta para os lotes, para o próximo.

O trato é sempre o de hoje, na hora em que a tela foi aberta. Para outro dia, vários lotes numa planilha, trato por animal ou insumos em depósitos diferentes, use **Rebanho > Nutrição**. A fórmula e o rateio do custo estão no manual de Nutrição.

- Mais de 30% de diferença do previsto, ou matéria seca acima do que o animal come: a tela pede para conferir os quilos.
- Falta de insumo no depósito: com sinal, a tela não deixa lançar e diz o que falta. Sem sinal, ela avisa pelo saldo guardado e deixa lançar. Se faltar mesmo quando o trato subir, ele aparece como recusado nas pendências.
- Sem sinal, o trato fica guardado no aparelho e sobe depois. Não duplica, mesmo que seja enviado duas vezes.

### Nota de cocho e sobra

Onde: **Campo > "Cocho"**.

**Dar a nota**

1. Confira o "Dia". Marque "Só lotes confinados" se quiser.
2. Toque no lote. Ao lado do nome aparece a nota do dia ou "sem nota".
3. Toque na nota. Ela é gravada na hora, com o ajuste do próximo trato que aparece ao lado, e a tela volta para os lotes:

| Nota | Nome           | Ajuste padrão no próximo trato |
| ---- | -------------- | ------------------------------ |
| -1   | Lambido        | mais 5%                        |
| 0    | Limpo          | mais 5%                        |
| 1    | Quase limpo    | sem mudança                    |
| 2    | Sobra moderada | menos 5%                       |
| 3    | Muita sobra    | menos 10%                      |
| 4    | Quase intacto  | menos 10%                      |

Para usar outro ajuste (de menos 50% a mais 50%) ou anotar uma observação, toque em "Mudar" **antes** de tocar na nota. Se o dia não for hoje, a tela da nota mostra a data.

Vale uma nota por lote por dia. Se duas pessoas derem nota, fica a mais recente pela hora do aparelho. Para corrigir, toque de novo no lote.

**Registrar a sobra**

1. Toque em "Registrar sobra", embaixo do lote. A linha só aparece se o lote já teve trato e mostra a data dele.
2. Digite os quilos. Não pode passar do que foi fornecido. Deixar vazio limpa a sobra.

A sobra é descartada: não volta ao estoque e continua no custo do lote.

No alto da tela aparece quantos lotes já têm nota. A eficiência do trato e a sobra dos últimos 7 dias ficam em **Rebanho > Nutrição**, na aba "Leitura de Cocho".

### Sessão de curral

Onde: **Rebanho > Sanidade > "Sessão de curral"**. Use quando os animais passam um a um e recebem vacina, remédio ou peso no mesmo dia.

1. Informe a data e o "Responsável".
2. Preencha o manejo: título, "Tipo de manejo", "Produto do estoque (opcional)" e "Dose por animal (ex.: 2 ml)". "Outro manejo na sessão" acrescenta mais um.
3. No campo "Brinco (visual ou eletrônico) + Enter", passe o bastão ou digite.
4. Se pesar, preencha "Peso agora (kg), opcional".
5. Confira a lista "Lidos nesta sessão". Cada linha pode ser desfeita.
6. Toque em "Encerrar sessão (N)".

O que grava: um registro de manejo com todos os animais e uma pesagem para cada peso informado.

O que recusa: brinco já lido, não encontrado, animal que ainda não chegou e animal que saiu do rebanho. Se dois animais têm o mesmo brinco, mostra os dois para escolher.

Cuidados:

- A **leitura precisa de sinal**, porque cada brinco é procurado no servidor. Só o encerramento pode esperar.
- Peso abaixo de 5 kg ou acima de 1.500 kg é ignorado sem aviso.
- Tudo é gravado como vacina. Se o manejo foi vermífugo ou remédio, corrija depois em Sanidade, ou use "Vacinar ou tratar".
- Se só as pesagens forem recusadas, o sistema avisa que o manejo já foi gravado. Corrija o peso e encerre de novo: o produto não é aplicado duas vezes.

### Enviar o que ficou guardado

O sistema tenta enviar sozinho: a cada 30 segundos, quando o sinal volta e quando a tela é aberta de novo.

Para acompanhar, abra **Pendências**, na barra de baixo. Cada linha diz o que foi feito, quando e por que está esperando.

| Situação      | O que quer dizer                                     | O que fazer                                                     |
| ------------- | ---------------------------------------------------- | --------------------------------------------------------------- |
| "Aguardando:" | Falta sinal, ou a sessão venceu                      | Esperar, ou tocar em "Enviar". Se pedir, entre de novo na conta |
| "Recusado:"   | O servidor respondeu e não aceitou. O motivo aparece | "Abrir para corrigir", "Tentar de novo" ou "Descartar"          |

Regras da fila:

- Nada é apagado sozinho. Só o botão "Descartar" apaga, e ele pergunta antes.
- Os lançamentos sobem na ordem em que foram feitos.
- Só sobem os lançamentos de quem está com a conta aberta. Se duas pessoas usam o mesmo aparelho, cada uma precisa entrar para enviar os seus.
- Uma pesagem do mesmo animal, no mesmo dia e com o mesmo peso conta como já enviada. Com peso diferente, é recusada e mostra o brinco. As outras são gravadas.
- Ao sair da conta com lançamentos guardados, o sistema avisa quantos faltam.

O que entra na fila sem sinal:

| Tarefa                                            | Funciona sem sinal              |
| ------------------------------------------------- | ------------------------------- |
| Pesar (com apartação por peso), vacinar, tratar   | sim                             |
| Nasceu, Morreu                                    | sim                             |
| Mudar de lote, mudar de pasto                     | sim                             |
| Nota de cocho, sobra, trato                       | sim                             |
| Cadastrar animal                                  | sim                             |
| Castrar e desmamar dentro da pesagem em massa     | não: refaça quando houver sinal |
| Pôr em lote, na pesagem em massa, animal sem lote | não: refaça quando houver sinal |
| Castrar pela tela Animais                         | sim                             |
| Trocar brinco no curral                           | não                             |
| Ler brincos na "Sessão de curral"                 | não                             |

## Regras de cálculo

**Ganho por dia mostrado na pesagem.** Peso novo menos o anterior, dividido pelos dias.
Exemplo: 380 kg hoje e 350 kg há 28 dias = 30 ÷ 28 = 1,071 kg por dia. O peso anterior é o da última pesagem **antes** da data informada.

**Jejum.** Quando uma pesagem é em jejum e a outra não, o peso cheio perde a quebra (4% por padrão).
Exemplo: 400 kg cheio vale 384 kg para comparar com uma pesagem em jejum. O resultado aparece como "ajustado".

**Dose por peso.** Dose × peso do animal ÷ base.
Exemplo: "1 ml/50 kg" em um boi de 400 kg = 8 ml. Cada animal usa o próprio peso.

**Faixa de peso aceita.** Vem da categoria (exemplo: Garrote de 80 a 480 kg) e abre conforme o peso anterior: de 50% a 130% dele. Um garrote que pesava 470 kg pode ir até 611 kg.

**Próximo trato pela nota do cocho.** Fornecido no dia × (1 + ajuste).
Exemplo: 980 kg com nota 2 (menos 5%) = 931 kg no dia seguinte. Se saírem animais do lote, o valor cai na mesma proporção.

**Eficiência do trato.** Fornecido ÷ previsto.
Exemplo: 980 kg de 1.000 kg previstos = 98%.

Os percentuais do cocho, a quebra de jejum e o peso do boi gordo são ajustados em **Configurações > Rebanho > "Parâmetros Zootécnicos"**.

## O que este módulo envia e recebe de outros

| Ação              | Módulo que muda               | O que muda                                                       | Como desfazer                                        |
| ----------------- | ----------------------------- | ---------------------------------------------------------------- | ---------------------------------------------------- |
| Pesar             | Rebanho, Confinamento, Painel | Peso atual, ganho, categoria, lotação do pasto                   | Editar ou excluir em Pesagens & GMD                  |
| Vacinar ou tratar | Estoque, Sanidade, Embarques  | Baixa do produto, custo no animal, carência que bloqueia o abate | Excluir o manejo em Sanidade                         |
| Nasceu            | Reprodução, Rebanho           | Matriz deixa de ser prenha, cria entra no rebanho                | Corrigir ou excluir o parto em Reprodução            |
| Morreu            | Rebanho, Lotes, Financeiro    | Sai do rebanho, custo vira perda, indenização fica prevista      | "Desfazer baixa" na ficha                            |
| Mudar de lote     | Lotes, Pastos                 | Ocupação dos dois lotes e pasto dos animais                      | "Estornar mov. de lote" na ficha (o pasto não volta) |
| Mudar de pasto    | Pastos                        | Lotação, dias de ocupação e de descanso, altura do capim         | Fazer a mudança de volta                             |
| Nota de cocho     | Nutrição                      | Previsto do próximo trato                                        | "Corrigir nota do cocho"                             |
| Sobra             | Nutrição                      | Consumo do lote. O custo não muda                                | Deixar o campo vazio                                 |
| Trato             | Estoque, Nutrição             | Baixa da ração e custo no lote                                   | Estorno na tela Nutrição                             |

O Campo **recebe**: animais, lotes e pastos do Rebanho; produtos, carência e saldo do Estoque; dieta da Nutrição; prenhez da Reprodução.

## O que foi testado

| Assunto                                                                                       | Como foi conferido             | Onde está a prova                                                                                  | Situação                    |
| --------------------------------------------------------------------------------------------- | ------------------------------ | -------------------------------------------------------------------------------------------------- | --------------------------- |
| Pesagem sem sinal sobe sozinha; a recusada explica o motivo                                   | Uso pelas telas                | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md` (Lote 13)                                      | testado                     |
| Pesagem, vermífugo, trato e morte no banco real                                               | Uso pelas telas                | Mesmo arquivo, rotina de 24/12/2026 (não diz se foi pela tela do Modo Campo)                       | testado                     |
| Modo Campo abre sem internet depois do login                                                  | Uso pelas telas                | Mesmo arquivo (Lote 12)                                                                            | testado                     |
| Dados guardados no aparelho: o que guarda e quando renova sozinho                             | Teste automático               | `src/lib/modoCampo.test.ts` e `src/lib/preparoDoCampo.test.ts`                                     | testado                     |
| Saber se há sinal de verdade e voltar sozinho                                                 | Teste automático               | `src/lib/conexao.test.ts`, `src/lib/listaComCache.test.ts`                                         | testado                     |
| Fila: ordem, sem descarte, sem duplicar, só do usuário                                        | Teste automático               | `src/lib/__tests__/offlineJobs.test.ts` e `offlineJobsCampo.test.ts`                               | testado                     |
| Envio de cada tipo de lançamento guardado                                                     | Teste automático               | `src/lib/__tests__/offlineJobHandlers.test.ts`                                                     | testado                     |
| Sair da conta com lançamentos guardados                                                       | Teste automático               | `src/lib/sairDaConta.test.ts`                                                                      | testado                     |
| Pesos digitados voltam depois de recarregar                                                   | Teste automático               | `src/lib/rascunhoPesagem.test.ts`                                                                  | testado                     |
| Pesar um a um: ganho, recusa, correção, apartação, balança e sem sinal                        | Teste automático               | `src/pages/Bovinocultura/components/CampoPesar.test.tsx`                                           | testado                     |
| Escolha e registro em telas separadas; início só com o que a pessoa lança                     | Teste automático               | `src/pages/Bovinocultura/ModoCampo.test.tsx`                                                       | testado                     |
| Aviso "Nenhuma fazenda aberta"                                                                | Teste automático               | `src/pages/Bovinocultura/ModoCampo.test.tsx`                                                       | testado                     |
| Jejum, faixas de peso, regras da passada e do resumo                                          | Teste automático               | `src/utils/curral.test.ts`                                                                         | testado                     |
| Leitura do bastão e do brinco                                                                 | Teste automático               | `src/utils/leituraBastao.test.ts`, `src/pages/Bovinocultura/buscaAnimal.test.ts`                   | testado                     |
| Leitura de marcas de balança com amostras feitas para o teste                                 | Teste automático               | `src/utils/scaleParsers.test.ts`                                                                   | testado (sem aparelho real) |
| Nasceu: resultado do parto, fila e recusa                                                     | Teste automático               | `src/lib/partoCampo.test.ts`                                                                       | testado                     |
| Nasceu: matriz deixa de ser prenha, cria entra, sem duplicar                                  | Cenário de banco               | `supabase/tests/cenario_lote3_sanidade_reproducao.sql` (REP-01)                                    | testado                     |
| Quais fêmeas podem parir; baixa guardada some da lista                                        | Teste automático               | `src/lib/modoCampoLista.test.ts`                                                                   | testado                     |
| Apartar agrupa por lote de origem                                                             | Teste automático               | `src/lib/apartarCampo.test.ts`                                                                     | testado                     |
| Vacina reenviada não baixa o estoque duas vezes                                               | Cenário de banco               | `supabase/tests/cenario_manejo_client_uuid_pct30.sql`                                              | testado (\*)                |
| Baixa, associação a lote e pasto reenviados não duplicam                                      | Cenário de banco               | `supabase/tests/cenario_pct31_idempotencia.sql`                                                    | testado (\*)                |
| Castração e desmama reenviadas não duplicam                                                   | Cenário de banco               | `supabase/tests/cenario_pct31_idempotencia_castracao_desmama.sql`                                  | testado (\*)                |
| O que o aparelho lembra; vacina, lote, nascimento, trato e cocho com menos toques             | Teste automático               | `src/lib/campoMemoria.test.ts`, `ModoCampo.test.tsx`, `CampoTrato.test.tsx`, `CampoCocho.test.tsx` | testado                     |
| Nota de cocho, previsto e sobra                                                               | Teste automático               | `src/utils/cocho.test.ts`, `src/lib/cochoOffline.test.ts`                                          | testado                     |
| Sessão de curral: repetido, não encontrado, um manejo só                                      | Teste automático               | `CurralSessaoModal.test.tsx` e `curralSessao.test.ts` (em `src/pages/Bovinocultura/components`)    | testado                     |
| Quem vê cada tarefa e quem abre direto no Campo                                               | Teste automático               | `src/utils/menuAcesso.campo.test.ts`                                                               | testado                     |
| Pesar um a um, Nasceu, Mudar de lote, Mudar de pasto e Cocho gravados pela tela no banco real | Nunca testado                  | Não há registro                                                                                    | não testado                 |
| Passada completa (peso, vacina, castração, desmama e lote)                                    | Nunca testado de ponta a ponta | Só as partes têm teste                                                                             | não testado                 |
| Celular Android ou iPhone de verdade                                                          | Nunca testado                  | `docs/manual/19-registro-de-testes.md`                                                             | não testado                 |
| Balança e leitor de brinco reais                                                              | Nunca testado                  | `docs/manual/19-registro-de-testes.md`                                                             | não testado                 |

(\*) O cenário existe e cobre o assunto, mas é anterior aos 14 lotes e não foi repetido em 24/12/2026.

## Limites e pendências

- **Passada com parte pendente.** Se castração ou desmama ficarem pendentes, não toque em salvar de novo sem conferir. Sem sinal, o manejo sanitário pode entrar duas vezes na fila e baixar o estoque em dobro. Feche a janela e faça só o que faltou pela tela do assunto.
- **Vacina recusada depois da pesagem gravada.** Salvar de novo para em "Animais já pesados nesta data". Lance a vacina por "Vacinar ou tratar".
- **Sessão de curral** precisa de sinal para ler o brinco, e a lista de produtos fica vazia sem sinal.
- **"Vacinar ou tratar"** grava sempre com a data de hoje e via intramuscular.
- **Voltar em "Nasceu"** descarta o que foi digitado sem avisar.
- **Produtos na passada sem sinal.** A lista de produtos do manejo dentro da pesagem em massa não tem cópia no aparelho: pode vir vazia. A carência também não é preenchida pelo produto nessa parte. Use "Vacinar ou tratar".
- A preparação vale para uma fazenda por vez.
- O Campo não faz entrada de estoque nem compra. Esses têm telas próprias.

## Dúvidas comuns

**Lancei sem sinal. Preciso ficar com o aplicativo aberto?**
Não precisa ficar aberto na hora. Quando estiver com sinal, abra o sistema com a mesma conta e espere o número sair de **Pendências**, na barra de baixo.

**Troquei de celular. Os lançamentos guardados vão junto?**
Não. Eles ficam só no aparelho em que foram feitos. Envie tudo antes de trocar, apagar os dados do navegador ou emprestar o aparelho.

**Um lançamento ficou "Recusado". Perdi?**
Não. Ele continua guardado. Leia o motivo, corrija e tente de novo. Só some se você tocar em "Descartar".

**A pesagem salva de novo vai duplicar?**
Não. É uma pesagem por animal por dia. Com o mesmo peso, o sistema entende que já foi enviada.

**Por que o animal não aparece na lista?**
Veja nesta ordem: a fazenda do topo, o filtro de lote, se ele já saiu do rebanho, se ainda consta "A chegar" e se já tem uma baixa esperando envio.

**Errei a nota de cocho. E agora?**
Toque em "Corrigir nota do cocho" no mesmo lote e dia.

**Posso pesar hoje e lançar amanhã?**
Sim. Em **Pesar > "Ajustes"**, mude a data para o dia da pesagem.

**O bezerro nasceu, mas a vaca não constava prenha.**
Pode registrar mesmo assim, desde que ela tenha idade para parir. Se o servidor recusar, a mensagem diz o motivo.

**Morreu e eu marquei o animal errado.**
Abra a ficha dele em Animais (aba "Saídas") e use "Desfazer baixa". Precisa de permissão para excluir em Animais.
