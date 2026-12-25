# Modo Campo

## O que faz

O Modo Campo é a parte do sistema feita para o celular, no curral e no pasto. Ele mostra botões grandes, pede só o necessário e continua funcionando sem sinal. O que for lançado sem internet fica guardado no aparelho e sobe sozinho quando o sinal volta.

Telas e atalhos (menu **Campo**):

| Atalho do menu              | Endereço                        | Para que serve                          |
| --------------------------- | ------------------------------- | --------------------------------------- |
| "Todas as tarefas"          | `/rebanho/campo`                | Abre o Modo Campo com todos os botões   |
| "Pesar"                     | `/rebanho/campo?tarefa=pesar`   | Pesagem em massa                        |
| "Manejo (vacina e remédio)" | `/rebanho/campo?tarefa=tratar`  | Vacina, vermífugo ou tratamento         |
| "Nasceu"                    | `/rebanho/campo?tarefa=nasceu`  | Parto e cadastro da cria                |
| "Morreu"                    | `/rebanho/campo?tarefa=morreu`  | Morte e outras baixas                   |
| "Mudar lote"                | `/rebanho/campo?tarefa=apartar` | Troca de lote                           |
| "Mudar de pasto"            | `/rebanho/campo?tarefa=mover`   | Troca de pasto                          |
| "Trato"                     | `/rebanho/nutricao?lancar=1`    | Abre a tela Nutrição já no lançamento   |
| "Nota de cocho"             | `/rebanho/campo?tarefa=cocho`   | Nota e sobra do cocho                   |
| "Abastecer"                 | `/frota/campo?tarefa=abastecer` | Abre a Frota no campo (manual da Frota) |

No celular, os mesmos atalhos aparecem no botão **"Lançar"** da barra de baixo.

Dentro da tela "Modo Campo" os botões têm nomes um pouco diferentes: **"Pesar"**, **"Mover de pasto"**, **"Nasceu"**, **"Morreu"**, **"Vacinar / Tratar"**, **"Apartar"** e **"Cocho"**.

Duas tarefas de curral ficam fora do Modo Campo, mas estão neste manual:

- **Trato**: tela **Rebanho > Nutrição**.
- **"Sessão de curral"**: botão na tela **Rebanho > Sanidade**.

Quem tem acesso:

- Para abrir o Modo Campo: permissão de ver Animais.
- Para cada atalho aparecer: permissão de **lançar** naquele assunto. "Pesar" pede pesagem, "Manejo" pede sanidade, "Nasceu" e "Morreu" pedem animais, "Mudar lote" pede lotes, "Mudar de pasto" pede pastos, "Trato" e "Nota de cocho" pedem nutrição, "Abastecer" pede abastecimento da frota.
- Perfis padrão que lançam no campo: Proprietário, Gerente da Fazenda, Capataz / Vaqueiro e Veterinário.
- Quem lança em animais e estoque, mas não vê financeiro, compras, comercial nem administração (caso do Capataz / Vaqueiro), entra no sistema **direto no Modo Campo**.
- Plano: o Modo Campo vem junto com o módulo Rebanho. Cada atalho também depende de a tela do assunto estar no plano. Sem o módulo de máquinas, "Abastecer" não aparece.

## Antes de começar

1. **Fazenda** escolhida no menu. Sem fazenda aberta, a tela mostra "Nenhuma fazenda aberta".
2. **Animais** cadastrados, com brinco. Animal sem brinco, ou com brinco de um só caractere, não aparece na pesagem em massa.
3. **Lotes** e **pastos** cadastrados.
4. **Produtos** com saldo em **depósito** da mesma fazenda, para vacina, remédio e ração.
5. **Dieta** ligada ao lote, para o trato e a nota de cocho.
6. Abrir o sistema com sinal antes de sair da sede, para os dados ficarem no aparelho (ver a primeira tarefa abaixo).

## Como usar

### Dados guardados no aparelho

Não há botão obrigatório. Com sinal, o sistema guarda sozinho os dados da fazenda aberta e renova a cópia a cada 4 horas, na virada do dia e quando o sinal volta.

Onde isso acontece: no celular e no tablet, para quem é do campo (Capataz / Vaqueiro) e em qualquer computador em que o Modo Campo já foi aberto.

O que fica no aparelho: lotes, pastos, animais vivos, animais por lote para pesar, raças, produtos, depósitos, saldos, quadro do cocho do dia e listas da frota.

Antes de sair da sede, abra **Campo > Todas as tarefas** e confira a faixa:

- "Pronto para usar sem sinal. Dados de DD/MM, HH:MM."
- "Guardando os dados da fazenda neste aparelho…": espere terminar com o sistema aberto.
- "Guardado em ..., mas faltaram N listas": toque em "Ver o que faltou". O sistema tenta de novo sozinho em 15 minutos.
- "Os dados desta fazenda ainda não foram guardados neste aparelho": abra o sistema num lugar com sinal.

O botão **"Atualizar agora"**, na mesma faixa, serve para quem acabou de cadastrar algo e quer levar já. Ele some sem internet.

O sistema precisa ser aberto com sinal pelo menos uma vez no dia: fechado, ele não baixa nada. A cópia vale para a fazenda aberta. Sair da conta apaga a cópia. Enquanto houver lançamento esperando envio, a renovação automática espera ele subir.

### Saber se está com sinal

No alto da tela há uma faixa de situação:

- "Com sinal. Nenhum lançamento esperando envio."
- "Sem sinal. Os lançamentos de campo ficam guardados neste aparelho."
- "O servidor está demorando para responder." A internet funciona, mas o sistema está lento. Não é falta de sinal.
- "N lançamentos aguardando envio, N recusados".

O sistema não confia no ícone do celular. Ele tenta falar com o servidor de verdade. Um Wi-Fi ligado sem internet conta como sem sinal.

O botão **"Ver"** abre as pendências de envio.

### Escolher os animais

Vale para "Morreu", "Vacinar / Tratar", "Apartar" e "Nasceu".

1. Se quiser, filtre por lote em "Todos os lotes".
2. No campo **"Digite o brinco ou leia o chip"**, digite parte do brinco ou passe o bastão.
3. Toque no animal. Com o brinco completo, ou o chip, Enter já escolhe, desde que só um animal tenha aquele número.
4. Os escolhidos aparecem em "Escolhidos: ...".

A lista mostra até 30 animais. Passando disso, aparece "Mostrando 30 animais. Digite mais do brinco para achar o seu."

Aparecem só animais ativos ou em quarentena da fazenda aberta. Animal com baixa ainda esperando sinal some da lista, para ninguém dar baixa duas vezes.

Sem sinal, a tela avisa "Sem sinal: usando a lista guardada em ...", com a data da cópia.

### Pesar

Onde: **Campo > "Pesar"**. Abre "Lançamento Rápido em Massa (Modo Curral)". É a mesma janela do botão "Pesagem em massa" da tela Pesagens & GMD.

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

### Manejo: vacinar ou tratar

Onde: **Campo > "Manejo (vacina e remédio)"** ou botão "Vacinar / Tratar".

1. Escolha os animais.
2. "Tipo": Vacina, Vermífugo ou Tratamento.
3. "Produto do estoque" (obrigatório).
4. "Descrição (ex.: Aftosa)": já vem com o nome do produto.
5. "Dose (ex.: 5 ml ou 1 ml/50 kg)" (obrigatória). A tela mostra quanto vai gastar no total.
6. "Carência de abate (dias)": vem do cadastro do produto. Confira.
7. Opcional: "Lote do frasco" e "Validade do frasco". Frasco vencido é recusado.
8. Toque em "Registrar em N animais".

O que grava: manejo realizado hoje, por via intramuscular, saída do estoque, custo em cada animal e prazo de carência.

Esta tela não aceita outra data nem outra via. Para manejo de outro dia, agendado, com veterinário ou conta a pagar, use **Rebanho > Sanidade**.

Como desfazer: na tela Sanidade, exclua o manejo. O produto volta ao estoque.

### Nasceu

Onde: **Campo > "Nasceu"**.

1. Em "Qual matriz pariu?", escolha a mãe. Aparecem fêmeas com 18 meses ou mais, as prenhas (que vêm primeiro) e as sem data de nascimento.
2. "Data do nascimento": hoje, ou um dia anterior.
3. Para a cria, toque em "Macho" ou "Fêmea" e em "Viva" ou "Morta". O sexo é obrigatório para cria viva.
4. Opcional: "Peso em kg (se pesou)", de 1 a 90 kg, e "Brinco (se já tem)".
5. "Precisou de ajuda para nascer?": Não ou Sim.
6. Se nasceram dois, toque em "Nasceram gêmeos".
7. Toque em "Registrar nascimento".

O que grava:

- o parto na ficha da matriz, que deixa de constar como prenha;
- cada cria viva no rebanho, com mãe, raça, data e peso ao nascer;
- cria sem brinco recebe um número provisório, tirado do número da mãe.

O resultado do parto é "Natimorto" quando todas as crias nasceram mortas, "Distocia" quando houve ajuda e "Normal" nos outros casos.

O que recusa: data futura, peso fora de 1 a 90 kg, brinco repetido e as regras de reprodução do servidor, como dois partos da mesma vaca com intervalo curto demais.

**Não sabe quem é a mãe?** Toque em "Não sei qual é a mãe: cadastrar só o bezerro". Abre o cadastro de animal. Nesse caso nenhuma vaca recebe o parto.

**Atenção:** "Voltar" apaga o que foi digitado, sem perguntar.

Como corrigir: abra a ficha da matriz ou **Rebanho > Reprodução** e edite o parto. Mudar a data do parto muda também a data de nascimento da cria.

### Morreu

Onde: **Campo > "Morreu"**. Escolha o animal e abre "Registrar baixa".

1. Tipo: "Morte", "Abate interno (consumo na fazenda)", "Roubo / extravio" ou "Doação".
2. "Data da baixa".
3. "Causa": obrigatória na morte.
4. "Peso (kg)": obrigatório no abate interno.
5. "Indenização (R$)" e "Nº do laudo / B.O.": quando houver seguro ou indenização a receber. O laudo é obrigatório se houver valor.
6. Toque em "Confirmar baixa".

O animal sai do rebanho, do lote e do pasto. O custo dele vira perda do lote na morte e no roubo.

O que recusa: data futura, data antes do nascimento ou do último registro do animal, e abate interno de animal em carência. O abate interno é feito um animal por vez.

Como desfazer: abra a ficha do animal e use "Desfazer baixa", com o motivo. O animal volta para o lote e o pasto de antes, se eles ainda aceitarem.

### Mudar lote (apartar)

Onde: **Campo > "Mudar lote"** ou botão "Apartar".

1. Escolha os animais.
2. "Para qual lote?".
3. Toque em "Apartar N animais".

Grava hoje, com o motivo "Apartação no Modo Campo". Os animais vão também para o pasto do lote de destino.

O que recusa: lote de outra fazenda, lote cheio, sexo que o lote não aceita, lote que exige brinco eletrônico, animal em quarentena. Se todos já estão no lote, avisa "Os animais escolhidos já estão nesse lote."

Como desfazer: na ficha do animal, "ESTORNAR MOV. DE LOTE". O pasto não volta sozinho: confira.

### Mudar de pasto

Onde: **Campo > "Mudar de pasto"** ou botão "Mover de pasto". Abre "Remanejamento de Pasto".

1. "Pasto de Origem" e "Pasto de Destino".
2. "Data do Remanejamento" e "Motivo do Remanejamento".
3. Opcional: altura do capim na saída e na entrada, em centímetros.
4. Marque os animais, ou "Marcar todos".
5. Confira o medidor "Pressão de Pastejo Pós-Transferência".
6. Toque em "Revisar Remanejamento (N)" e confirme.

Regras:

- Pasto em reforma ou em carência de produto: recusa.
- Pasto em descanso: pergunta antes. Se confirmar, ele passa a "Em Pastejo".
- Pasto superlotado: só avisa.
- Se a origem ficar vazia, o sistema oferece "Colocar em descanso".
- Marcando o lote inteiro, com sinal, o pasto do lote também muda.

**Sem sinal, com o lote inteiro:** os animais e o pasto do cadastro do lote mudam juntos quando o sinal volta. Sem sinal, a tela não avalia a lotação nem se o pasto de destino está em reforma.

### Trato

Onde: **Campo > "Trato"**, ou o ícone de trigo "Lançar trato" dentro de "Cocho". Abre a tela Nutrição.

O lançamento completo, com fórmula e rateio, está no manual de Nutrição. No campo, o que muda é:

- Sem sinal, o trato fica guardado no aparelho e sobe depois. Não duplica, mesmo que seja enviado duas vezes.
- Um trato fora do previsto normalmente pede confirmação. Sem sinal, o sistema aceita sozinho e grava o motivo "lançado sem sinal".
- Se faltar estoque quando o trato subir, ele aparece como recusado nas pendências.

### Nota de cocho e sobra

Onde: **Campo > "Nota de cocho"** ou botão "Cocho".

**Dar a nota**

1. Confira o "Dia". Marque "Só lotes confinados" se quiser.
2. No lote, toque em "Dar nota do cocho".
3. Escolha a nota:

| Nota | Nome           | Ajuste padrão no próximo trato |
| ---- | -------------- | ------------------------------ |
| -1   | Lambido        | mais 5%                        |
| 0    | Limpo          | mais 5%                        |
| 1    | Quase limpo    | sem mudança                    |
| 2    | Sobra moderada | menos 5%                       |
| 3    | Muita sobra    | menos 10%                      |
| 4    | Quase intacto  | menos 10%                      |

4. Se quiser, mude o ajuste (de menos 50% a mais 50%).
5. Toque em "Salvar nota".

Vale uma nota por lote por dia. Se duas pessoas derem nota, fica a mais recente pela hora do aparelho. Para corrigir, use "Corrigir nota do cocho".

**Registrar a sobra**

1. Toque em "Registrar sobra do último trato".
2. Digite os quilos. Não pode passar do que foi fornecido. Deixar vazio limpa a sobra.

A sobra é descartada: não volta ao estoque e continua no custo do lote.

No alto da tela aparecem "Cochos lidos no dia", "Eficiência do trato (7 dias)" e "Sobra de cocho (7 dias)".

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
- Tudo é gravado como vacina. Se o manejo foi vermífugo ou remédio, corrija depois em Sanidade, ou use "Vacinar / Tratar".
- Se só as pesagens forem recusadas, o sistema avisa que o manejo já foi gravado. Corrija o peso e encerre de novo: o produto não é aplicado duas vezes.

### Enviar o que ficou guardado

O sistema tenta enviar sozinho: a cada 30 segundos, quando o sinal volta e quando a tela é aberta de novo.

Para acompanhar, abra **"Pendências de envio"** (botão "Ver"). Cada linha diz o que foi feito, quando e por que está esperando.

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

| Tarefa                                          | Funciona sem sinal              |
| ----------------------------------------------- | ------------------------------- |
| Pesar, vacinar, tratar                          | sim                             |
| Nasceu, Morreu                                  | sim                             |
| Mudar lote, mudar de pasto                      | sim                             |
| Nota de cocho, sobra, trato                     | sim                             |
| Cadastrar animal                                | sim                             |
| Castrar e desmamar dentro de "Pesar"            | não: refaça quando houver sinal |
| Pôr em lote, dentro de "Pesar", animal sem lote | não: refaça quando houver sinal |
| Castrar pela tela Animais                       | sim                             |
| Trocar brinco no curral                         | não                             |
| Ler brincos na "Sessão de curral"               | não                             |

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

| Ação             | Módulo que muda               | O que muda                                                       | Como desfazer                                        |
| ---------------- | ----------------------------- | ---------------------------------------------------------------- | ---------------------------------------------------- |
| Pesar            | Rebanho, Confinamento, Painel | Peso atual, ganho, categoria, lotação do pasto                   | Editar ou excluir em Pesagens & GMD                  |
| Vacinar / Tratar | Estoque, Sanidade, Embarques  | Baixa do produto, custo no animal, carência que bloqueia o abate | Excluir o manejo em Sanidade                         |
| Nasceu           | Reprodução, Rebanho           | Matriz deixa de ser prenha, cria entra no rebanho                | Corrigir ou excluir o parto em Reprodução            |
| Morreu           | Rebanho, Lotes, Financeiro    | Sai do rebanho, custo vira perda, indenização fica prevista      | "Desfazer baixa" na ficha                            |
| Mudar lote       | Lotes, Pastos                 | Ocupação dos dois lotes e pasto dos animais                      | "ESTORNAR MOV. DE LOTE" na ficha (o pasto não volta) |
| Mudar de pasto   | Pastos                        | Lotação, dias de ocupação e de descanso, altura do capim         | Fazer a mudança de volta                             |
| Nota de cocho    | Nutrição                      | Previsto do próximo trato                                        | "Corrigir nota do cocho"                             |
| Sobra            | Nutrição                      | Consumo do lote. O custo não muda                                | Deixar o campo vazio                                 |
| Trato            | Estoque, Nutrição             | Baixa da ração e custo no lote                                   | Estorno na tela Nutrição                             |

O Modo Campo **recebe**: animais, lotes e pastos do Rebanho; produtos, carência e saldo do Estoque; dieta da Nutrição; prenhez da Reprodução.

## O que foi testado

| Assunto                                                                  | Como foi conferido             | Onde está a prova                                                                               | Situação                    |
| ------------------------------------------------------------------------ | ------------------------------ | ----------------------------------------------------------------------------------------------- | --------------------------- |
| Pesagem sem sinal sobe sozinha; a recusada explica o motivo              | Uso pelas telas                | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md` (Lote 13)                                   | testado                     |
| Pesagem, vermífugo, trato e morte no banco real                          | Uso pelas telas                | Mesmo arquivo, rotina de 24/12/2026 (não diz se foi pela tela do Modo Campo)                    | testado                     |
| Modo Campo abre sem internet depois do login                             | Uso pelas telas                | Mesmo arquivo (Lote 12)                                                                         | testado                     |
| Dados guardados no aparelho: o que guarda e quando renova sozinho        | Teste automático               | `src/lib/modoCampo.test.ts` e `src/lib/preparoDoCampo.test.ts`                                  | testado                     |
| Saber se há sinal de verdade e voltar sozinho                            | Teste automático               | `src/lib/conexao.test.ts`, `src/lib/listaComCache.test.ts`                                      | testado                     |
| Fila: ordem, sem descarte, sem duplicar, só do usuário                   | Teste automático               | `src/lib/__tests__/offlineJobs.test.ts` e `offlineJobsCampo.test.ts`                            | testado                     |
| Envio de cada tipo de lançamento guardado                                | Teste automático               | `src/lib/__tests__/offlineJobHandlers.test.ts`                                                  | testado                     |
| Sair da conta com lançamentos guardados                                  | Teste automático               | `src/lib/sairDaConta.test.ts`                                                                   | testado                     |
| Pesos digitados voltam depois de recarregar                              | Teste automático               | `src/lib/rascunhoPesagem.test.ts`                                                               | testado                     |
| Pesagem recusada em parte não fecha a janela                             | Teste automático               | `src/pages/Bovinocultura/ModoCampo.test.tsx`                                                    | testado                     |
| Aviso "Nenhuma fazenda aberta"                                           | Teste automático               | `src/pages/Bovinocultura/ModoCampo.test.tsx`                                                    | testado                     |
| Jejum, faixas de peso, regras da passada e do resumo                     | Teste automático               | `src/utils/curral.test.ts`                                                                      | testado                     |
| Leitura do bastão e do brinco                                            | Teste automático               | `src/utils/leituraBastao.test.ts`, `src/pages/Bovinocultura/buscaAnimal.test.ts`                | testado                     |
| Leitura de marcas de balança com amostras feitas para o teste            | Teste automático               | `src/utils/scaleParsers.test.ts`                                                                | testado (sem aparelho real) |
| Nasceu: resultado do parto, fila e recusa                                | Teste automático               | `src/lib/partoCampo.test.ts`                                                                    | testado                     |
| Nasceu: matriz deixa de ser prenha, cria entra, sem duplicar             | Cenário de banco               | `supabase/tests/cenario_lote3_sanidade_reproducao.sql` (REP-01)                                 | testado                     |
| Quais fêmeas podem parir; baixa guardada some da lista                   | Teste automático               | `src/lib/modoCampoLista.test.ts`                                                                | testado                     |
| Apartar agrupa por lote de origem                                        | Teste automático               | `src/lib/apartarCampo.test.ts`                                                                  | testado                     |
| Vacina reenviada não baixa o estoque duas vezes                          | Cenário de banco               | `supabase/tests/cenario_manejo_client_uuid_pct30.sql`                                           | testado (\*)                |
| Baixa, associação a lote e pasto reenviados não duplicam                 | Cenário de banco               | `supabase/tests/cenario_pct31_idempotencia.sql`                                                 | testado (\*)                |
| Castração e desmama reenviadas não duplicam                              | Cenário de banco               | `supabase/tests/cenario_pct31_idempotencia_castracao_desmama.sql`                               | testado (\*)                |
| Nota de cocho, previsto e sobra                                          | Teste automático               | `src/utils/cocho.test.ts`, `src/lib/cochoOffline.test.ts`                                       | testado                     |
| Sessão de curral: repetido, não encontrado, um manejo só                 | Teste automático               | `CurralSessaoModal.test.tsx` e `curralSessao.test.ts` (em `src/pages/Bovinocultura/components`) | testado                     |
| Quem vê cada atalho e quem abre direto no Modo Campo                     | Teste automático               | `src/utils/menuAcesso.campo.test.ts`                                                            | testado                     |
| Nasceu, Apartar, Mudar de pasto e Cocho gravados pela tela no banco real | Nunca testado                  | Não há registro                                                                                 | não testado                 |
| Passada completa (peso, vacina, castração, desmama e lote)               | Nunca testado de ponta a ponta | Só as partes têm teste                                                                          | não testado                 |
| Celular Android ou iPhone de verdade                                     | Nunca testado                  | `docs/manual/19-registro-de-testes.md`                                                          | não testado                 |
| Balança e leitor de brinco reais                                         | Nunca testado                  | `docs/manual/19-registro-de-testes.md`                                                          | não testado                 |

(\*) O cenário existe e cobre o assunto, mas é anterior aos 14 lotes e não foi repetido em 24/12/2026.

## Limites e pendências

- **Passada com parte pendente.** Se castração ou desmama ficarem pendentes, não toque em salvar de novo sem conferir. Sem sinal, o manejo sanitário pode entrar duas vezes na fila e baixar o estoque em dobro. Feche a janela e faça só o que faltou pela tela do assunto.
- **Vacina recusada depois da pesagem gravada.** Salvar de novo para em "Animais já pesados nesta data". Lance a vacina por "Vacinar / Tratar".
- **Sessão de curral** precisa de sinal para ler o brinco, e a lista de produtos fica vazia sem sinal.
- **"Vacinar / Tratar"** grava sempre com a data de hoje e via intramuscular.
- **"Voltar" em "Nasceu"** descarta o que foi digitado sem avisar.
- **Produtos na passada sem sinal.** A lista de produtos do manejo dentro de "Pesar" não tem cópia no aparelho: pode vir vazia. A carência também não é preenchida pelo produto nessa parte. Use "Vacinar / Tratar".
- A preparação vale para uma fazenda por vez.
- O Modo Campo não faz abastecimento, estoque nem compra. Esses têm telas próprias.

## Dúvidas comuns

**Lancei sem sinal. Preciso ficar com o aplicativo aberto?**
Não precisa ficar aberto na hora. Quando estiver com sinal, abra o sistema com a mesma conta e espere a faixa mostrar "Nenhum lançamento esperando envio".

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
Sim. Mude a "Data da Pesagem Padrão" para o dia da pesagem.

**O bezerro nasceu, mas a vaca não constava prenha.**
Pode registrar mesmo assim, desde que ela tenha idade para parir. Se o servidor recusar, a mensagem diz o motivo.

**Morreu e eu marquei o animal errado.**
Abra a ficha dele em Animais (aba "Saídas") e use "Desfazer baixa". Precisa de permissão para excluir em Animais.
