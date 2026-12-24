# Confinamento

## O que faz

O Confinamento acompanha cada ciclo de curral, da entrada do lote até a saída. Ele conta os dias de cocho, projeta o peso, mostra a diária por cabeça e, no fechamento, calcula GMD, mortes, arrobas produzidas e custo da arroba. O gado confinado sai da lotação do pasto e volta para ele, com o mesmo lote, se o destino for recria.

Um **ciclo** é o período de um lote dentro de um curral. O curral continua cadastrado e pode receber outro ciclo depois.

Telas:

- **Bovinocultura > Confinamento** (`/bovinocultura/confinamento`), com duas abas: **"Currais Ativos"** e **"Histórico de Ciclos"** (`?tab=HISTORICO`).
- **"Novo registro"** (janela "Novo Curral de Confinamento"): entrada do lote.
- **"Fechar lote"** (janela "Check-out de Lote"): saída e fechamento.
- **"Ficha do ciclo"** (botão "Detalhes" na lista, "Histórico" no cartão): tudo o que aconteceu no curral, por data.
- **Relatórios > "Confinamento"** e **"Fechamento de Confinamento"**.

Quem tem acesso:

| Perfil padrão       | Ver | Registrar entrada, editar e fechar | Excluir |
| ------------------- | --- | ---------------------------------- | ------- |
| Proprietário        | sim | sim                                | sim     |
| Gerente da Fazenda  | sim | sim                                | não     |
| Capataz / Vaqueiro  | sim | sim                                | não     |
| Veterinário         | sim | sim                                | não     |
| Administrador geral | sim | sim                                | sim     |

- No fechamento e na ficha, os valores em dinheiro aparecem só para quem pode ver o Financeiro. Os demais veem os números do rebanho: dias, GMD, mortes e arrobas.
- Para mandar o lote de volta ao pasto, o usuário também precisa de permissão de editar Pastos.

Plano: a tela aparece quando o plano inclui a parte de Animais da Bovinocultura.

## Antes de começar

1. **Lote** criado, com os animais dentro. O lote é a fonte do número de cabeças.
2. **Pesagem de entrada** recente. O sistema usa a média das pesagens do lote feitas perto da data de entrada.
3. **Dietas** cadastradas em Nutrição, se for usar o plano de dietas.
4. **Parâmetros** em **Administração > Configurações > Bovinocultura > "Parâmetros Zootécnicos"**:
   - "Rendimento Padrão (%)": rendimento de carcaça, 52% de partida;
   - "Diária operacional do confinamento (R$/cab/dia)": mão de obra, energia e outros gastos de rotina que não são lançados no animal. Começa em zero;
   - "Confinamento: dias de adaptação": 15 de partida;
   - "Confinamento: terminação a partir de (% do ciclo)": 90 de partida.
5. **GTA**, se o destino for abate ou venda.

## Como usar

### Registrar a entrada de um lote

Onde: **Confinamento > "Novo registro"** (ou "Nova entrada").

**Etapa "1. Curral & Capacidade"**

1. Em "Curral cadastrado", escolha um curral já usado ou deixe "Novo curral (digite o nome abaixo)".
2. Informe "Nome do Curral / Piquete" (2 a 60 letras). O curral novo fica cadastrado para os próximos ciclos.
3. Informe "Capacidade (Animais)", de 1 a 20.000.
4. Com um curral cadastrado, dá para preencher a área e o "Cocho linear (m)" e clicar em "Salvar estrutura". O sistema avisa se, na lotação máxima, sobrar menos de 10 m² ou de 40 cm de cocho por cabeça.
5. Escolha a "Categoria Animal": Bezerro, Novilho, Boi Gordo ou Vaca de Descarte.
6. Confira o "Peso Médio Entrada (kg)". Depois que o lote é escolhido, na etapa 2, o sistema preenche com a média das pesagens. Se você digitar um valor mais de 5% diferente da média, aparece um aviso.

**Etapa "2. Planejamento"**

1. Informe "DOF Alvo (Dias)": quantos dias de cocho estão previstos (até 730). DOF quer dizer dias de cocho.
2. Informe "GMD Projetado (kg/dia)", até 5.
3. Informe "Data de Início". Pode ser no passado; a tela avisa. Se for no futuro, os dias só começam a contar nela.
4. Escolha o "Lote Vinculado" (obrigatório).
5. Se quiser, monte o "Plano de dietas (opcional)": dieta, "Do dia" e "Até o dia" do ciclo. O último período pode ficar sem fim.
6. Confira a "Projeção do Lote": peso de saída, data prevista, @ ganhas e receita do ganho pela cotação do dia. Leia os "Alertas de viabilidade".
7. Clique em "Iniciar Ciclo".

**Se os animais estão em pasto**, o sistema pergunta: "Remover do pasto e confinar". Ao confirmar, cada animal sai do pasto na data de início, com a movimentação no histórico. Ao cancelar, nada é gravado.

O que é recusado:

- curral ativo com o mesmo nome na mesma fazenda;
- lote que já está em outro curral;
- curral de outra fazenda ou inativo;
- plano com dieta em branco ou dia final menor que o inicial;
- lote não escolhido.

A entrada é gravada inteira ou não é gravada. Se der erro no meio, não fica curral pela metade.

### Editar um ciclo em andamento

Onde: botão **"Editar"** do curral.

Dá para mudar nome, capacidade, categoria, peso de entrada, dias previstos, GMD, data de início, lote e observações.

- **Trocar o lote:** só enquanto não há trato lançado. Com trato, o sistema recusa: "Encerre o ciclo e abra outro para o lote novo". Quando a troca é aceita, as cabeças que entraram são contadas de novo.
- **Plano de dietas:** não aparece na edição. Ele é definido só na entrada.
- Trocar o lote na edição não tira os animais novos do pasto. Faça a movimentação em Pastos.

### Acompanhar os currais

A lista ou os cartões mostram curral, lote, início, ocupação, dias de cocho sobre a meta, fase, peso projetado e diária.

**Fases:**

| Fase       | Quando                          |
| ---------- | ------------------------------- |
| Adaptação  | até 15 dias de cocho            |
| Engorda    | depois da adaptação             |
| Terminação | acima de 90% dos dias previstos |
| Encerrado  | depois do fechamento            |

Os 15 dias e os 90% podem ser mudados nos parâmetros.

**Avisos na linha:** "+Nd acima da meta", quando o ciclo passou do previsto, e "acima da capacidade", quando há mais animais que o informado.

**Cartões do topo:** "Animais Confinados", "GMD dos confinados", "Diária (R$/cab/dia)" e "Currais Ativos".

**Busca e filtros:** por curral ou lote. Em "Filtros Avançados" há "Fase do Ciclo", "Dias de Cocho (DOF)", "Diária (R$/cab/dia)" e "Peso Projetado (kg)". A opção "Pronto para Saída" traz os currais com 98% ou mais dos dias previstos.

**Exportar:** Excel (.CSV), Excel (.xlsx) ou PDF.

### Lançar o trato e a nota do cocho

É feito em **Nutrição**. O curral usa o que foi lançado para o lote. Quando o ciclo tem plano de dietas, o trato avisa se a dieta escolhida não é a prevista para o dia. Veja o manual de Nutrição.

### Ver a ficha do ciclo

Onde: botão **"Detalhes"** (lista) ou **"Histórico"** (cartão).

A ficha mostra um resumo (dias, tratos, kg fornecidos, custo da alimentação) e, por data, tratos, pesagens, entradas e saídas do lote. No ciclo encerrado, mostra o fechamento com GMD, peso de saída e custo da @ produzida ao lado da cotação do dia.

### Fechar o lote

Onde: **"Fechar lote"**, no topo ou no botão do curral.

**Passo 1.** Escolha o curral e clique em "Continuar para Dados de Saída".

**Passo 2.** Preencha:

1. "Data de Saída": da entrada até hoje.
2. "Peso Médio Final (kg)": peso médio real de saída, até 1.500 kg.
3. "Destino" e o que ele pede:

| Destino             | O que é preciso                                                                      | O que acontece com os animais    |
| ------------------- | ------------------------------------------------------------------------------------ | -------------------------------- |
| Frigorífico (Abate) | Romaneio montado para todos os animais do lote e "Nº GTA". Nenhum animal em carência | Saem pelo romaneio               |
| Venda Direta        | Romaneio ou venda registrada para todos e "Nº GTA"                                   | Saem pelo romaneio ou pela venda |
| Recria/Pasto        | Escolher o "Pasto que recebe o lote"                                                 | O lote inteiro vai para o pasto  |
| Outro Destino       | Nada além da data e do peso                                                          | Não mudam. Atualize em Animais   |

4. Confira o "Resumo do Fechamento": GMD, arrobas, cabeças que entraram, mortes, custo do ciclo, custo da @ e margem.
5. Clique em "Confirmar Check-out".

**Se o destino é abate ou venda e ainda há animais no lote**, o sistema não fecha o curral. Ele leva você para **Embarques & Romaneios** com o lote escolhido. Monte o romaneio e depois volte para fechar. Animais que vão ficar na fazenda precisam ser mudados de lote antes.

O que é recusado:

- data futura ou anterior à entrada;
- peso final menor que o de entrada (na tela) ou acima de 1.500 kg;
- GMD acima de 5 kg por dia, que é impossível;
- abate ou venda sem GTA;
- abate com animal em carência: a mensagem mostra quantos e a data de liberação;
- volta ao pasto sem escolher o pasto, com pasto de outra fazenda ou com pasto bloqueado.

O que só gera aviso: GMD abaixo de 0,3 ou acima de 2,5, ciclo com menos de 30 dias e curral sem peso de entrada (nesse caso, GMD e arrobas não são calculados).

### Mandar o lote de volta ao pasto

Onde: **"Fechar lote"**, destino **"Recria/Pasto"**.

1. Escolha o pasto. A lista traz os pastos da mesma fazenda do curral.
2. Confirme.

Todos os animais ativos e em quarentena vão para o pasto escolhido, na data de saída, com o motivo "Saída do confinamento". **O lote continua o mesmo**, com o histórico e o custo. A partir da saída, os gastos novos contam como recria.

### Excluir um curral lançado errado

Onde: botão **"Excluir"**. Exige permissão de excluir.

- Só funciona para um ciclo com zero dias de cocho e sem trato lançado.
- Com histórico, a orientação é fechar o ciclo ou editar os dados. O motivo é que o curral entra no custo dos animais.
- Excluir não devolve os animais ao pasto de onde saíram. Se foi o caso, mova o lote em Pastos.

### Corrigir um fechamento

Não existe botão para reabrir um ciclo encerrado. Confira o resumo antes de confirmar. Se o abate for desfeito no romaneio, os animais voltam ao lote, mas o ciclo continua encerrado: registre uma nova entrada para o lote.

## Regras de cálculo

**Dias de cocho.** Data de saída (ou hoje) − data de entrada. No fechamento, o mínimo é 1.

**Peso projetado.** Peso de entrada + dias × GMD. O GMD usado é, nesta ordem: o medido no lote, o do planejamento, o médio do rebanho. Passe o mouse no peso do cartão para ver qual foi usado.
Exemplo: entrada 400 kg, 60 dias, GMD de 1,5 = 490 kg.

**GMD realizado.** (Peso final − peso de entrada) ÷ dias.
Exemplo: (520 − 400) ÷ 100 = 1,200 kg por dia.

**Arrobas produzidas.** Carcaça que saiu − carcaça que entrou, dividido por 15 kg, vezes as cabeças. O animal que entra rende menos: o sistema usa o rendimento de saída menos 4 pontos.
Exemplo: 520 kg × 52% = 270,4 kg. 400 kg × 48% = 192,0 kg. Ganho de 78,4 kg de carcaça = 5,227 @ por cabeça. Com 3 cabeças, 15,68 @.

**Cabeças e mortalidade.** As cabeças que entraram são as que estavam no lote na entrada. Morte de ciclo anterior do mesmo lote não conta.
Mortalidade = mortes ÷ cabeças que entraram.

**Dias-animal.** Soma dos dias que cada animal ficou no lote dentro do ciclo. Quem saiu antes conta menos.

**Custo do ciclo (sem a compra).** Alimentação + sanidade + outros gastos do lote no período + diária operacional × dias-animal. A compra do boi magro fica de fora.
Exemplo: trato de R$ 150 e diária de R$ 2 × 300 dias-animal = R$ 750.

- Gasto feito quando o animal estava em outro lote não entra.
- Gasto feito no curral por um animal que saiu depois entra.

**Custo por cabeça-dia.** Custo do ciclo ÷ dias-animal. No exemplo: 750 ÷ 300 = R$ 2,50.

**Custo da @ produzida.** Custo do ciclo ÷ arrobas produzidas. No exemplo: 750 ÷ 15,68 = R$ 47,83. A tela mostra ao lado a cotação do dia, em vermelho quando o custo é maior.

**Diária da lista (R$/cab/dia).** Só alimentação: custo dos tratos dos últimos 30 dias ÷ (cabeças × dias). É diferente do custo por cabeça-dia do fechamento, que soma tudo. Curral sem trato lançado mostra a média da fazenda.

**Margem do lote.** Receita da venda − custo dos vendidos − custo das perdas − diária operacional. Enquanto o acerto do romaneio não é feito, aparece "pendente do acerto do romaneio".

De onde vem cada número: peso de entrada, do cadastro do ciclo; custos, dos lançamentos de Nutrição, Sanidade, Estoque e demais módulos; receita, do acerto do romaneio; rendimento e diária, dos Parâmetros Zootécnicos; cotação, do mercado.

## O que este módulo envia e recebe de outros

| Ação                           | Módulo que muda | O que muda                                                     | Como desfazer                            |
| ------------------------------ | --------------- | -------------------------------------------------------------- | ---------------------------------------- |
| Registrar entrada              | Pastos          | Animais saem do pasto e a lotação cai                          | Mover o lote de volta em Pastos          |
| Registrar entrada              | Custo do animal | Gastos a partir da data contam na fase de confinamento         | Editar a data de início                  |
| Fechar para Recria/Pasto       | Pastos e Lotes  | Lote inteiro vai para o pasto escolhido                        | Mover o lote em Pastos                   |
| Fechar qualquer destino        | Custo do animal | Gastos depois da saída contam como recria                      | Não há reabertura                        |
| Fechar                         | Relatórios      | Ciclo aparece em "Fechamento de Confinamento"                  | Não há reabertura                        |
| Plano de dietas                | Nutrição        | Aviso quando a dieta do trato é outra                          | Não editável depois da entrada           |
| Trato (Nutrição)               | Confinamento    | Diária, custo do ciclo e ficha; trava troca de lote e exclusão | Estornar o trato em Nutrição             |
| Manejo com carência (Sanidade) | Confinamento    | Bloqueia o fechamento para abate até a liberação               | Corrigir o manejo, se foi lançado errado |
| Pesagem                        | Confinamento    | GMD do lote, peso projetado e média de entrada                 | Corrigir em Pesagens                     |
| Morte de animal                | Confinamento    | Mortes e mortalidade no fechamento                             | Estornar a baixa em Animais              |
| Romaneio                       | Confinamento    | Libera o fechamento para abate ou venda; traz a receita        | Cancelar ou estornar o romaneio          |
| Quarentena                     | Confinamento    | O animal segue no lote e recebe trato, mas não embarca         | "Liberar da quarentena"                  |

## O que foi testado

| Assunto                                                         | Como foi conferido  | Onde está a prova                                                                     | Situação    |
| --------------------------------------------------------------- | ------------------- | ------------------------------------------------------------------------------------- | ----------- |
| Custo, cabeças e mortes só do ciclo atual                       | Cenário de banco    | `supabase/tests/cenario_lote7_custos.sql`                                             | testado     |
| Custo da @ = custo do ciclo ÷ arrobas                           | Cenário de banco    | `cenario_lote7_custos.sql`                                                            | testado     |
| Volta ao pasto com o mesmo lote; recusa sem pasto               | Cenário de banco    | `cenario_lote14_rebanho_e_estoque.sql`                                                | testado     |
| Trocar o lote: refaz as cabeças; recusa com trato               | Cenário de banco    | `cenario_lote14_p2_por_modulo.sql`                                                    | testado     |
| Excluir: recusa com trato e aceita sem trato                    | Cenário de banco    | `cenario_lote14_p2_por_modulo.sql`                                                    | testado     |
| GMD 1,200, 15,68 @, custo R$ 750 e R$ 2,50 por cabeça-dia       | Cenário de banco    | `cenario_pct15_resultado_lote.sql`                                                    | testado     |
| GMD acima de 5 é recusado                                       | Cenário de banco    | `cenario_pct15_resultado_lote.sql`                                                    | testado     |
| Fase do gasto pela data (recria ou confinamento)                | Cenário de banco    | `cenario_pct14_motor_custo.sql`                                                       | testado     |
| Entrada tira do pasto, recusa nome e lote repetidos             | Cenário de banco    | `cenario_pct33m_iniciar_ciclo_confinamento.sql`                                       | testado     |
| Curral reaproveitado e plano de dietas inválido                 | Cenário de banco    | `cenario_pct33s_curral_e_plano.sql`                                                   | testado     |
| Ficha do ciclo: tratos, pesagens e custo                        | Cenário de banco    | `cenario_pct33l_confinamento_ficha.sql`                                               | testado     |
| Acesso ao curral só da fazenda permitida                        | Cenário de banco    | `cenario_pct05_leituras.sql`                                                          | testado     |
| Montagem da ficha na tela                                       | Teste automático    | `src/pages/Bovinocultura/utils/fichaCiclo.test.ts`                                    | testado     |
| Aviso de 5% no peso e dieta do plano no dia                     | Teste automático    | `src/components/Forms/ConfinementExtras.test.ts`                                      | testado     |
| Conta das arrobas produzidas                                    | Teste automático    | `src/utils/zootecnia.test.ts`                                                         | testado     |
| Tela: abas, busca, lista e cartões                              | Teste automático    | `src/pages/Bovinocultura/ConfinementManagement.test.tsx`                              | testado     |
| Fechamento e ficha do curral na tela                            | Respostas simuladas | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md` (a conta de teste não tem curral) | parcial     |
| Morte pela tela Animais aparecendo na ficha do ciclo            | Nunca testado       | O cenário grava a morte direto, sem passar pela baixa                                 | não testado |
| Bloqueio por carência no fechamento para abate                  | Nunca testado       | Não encontrei cenário que cubra este caminho                                          | não testado |
| "Custo por @" do relatório "Fechamento de Confinamento"         | Nunca testado       | Não encontrei teste do cálculo                                                        | não testado |
| Entrada, ciclo e fechamento inteiros pelas telas, no banco real | Nunca testado       | Não há registro                                                                       | não testado |

Os cenários dos lotes 7 e 14 foram rodados em 24/12/2026. Os cenários com `pct` no nome são anteriores e não foram repetidos nessa data. Um deles, `cenario_pct20g_trava_lote_pasto.sql`, ainda espera a regra antiga, em que o lote era desfeito na volta ao pasto.

## Limites e pendências

- **Peso de saída:** o peso médio fica só no ciclo. Para ter o peso por animal, lance em Pesagens.
- **Mortes durante o ciclo:** o número de mortes é gravado no fechamento. Antes disso, a lista e a ficha podem mostrar zero mesmo com baixa registrada. O resumo do fechamento conta certo.
- **Ficha depois da saída:** as pesagens só aparecem para os animais que ainda estão no lote.
- **Plano de dietas** não pode ser mudado depois da entrada.
- **Ciclo encerrado não reabre.** Desfazer um abate devolve os animais, mas não o ciclo.
- **Filtro de fase:** os rótulos dizem "até 15 dias" e "> 90% DOF" mesmo quando os parâmetros são outros. A conta usa os parâmetros.
- **Diária operacional** é um valor único por conta. Com zero, o custo do ciclo só soma o que foi lançado.
- A tela carrega até 500 currais por aba.

## Dúvidas comuns

**Fechei para abate e o sistema me mandou para o romaneio. Por quê?**
O gado precisa sair por um romaneio antes de o curral fechar. Monte o romaneio e volte.

**Uma parte do lote vai para o frigorífico e outra fica. O que faço?**
Embarque os que vão. Mude os que ficam para outro lote. Depois feche o curral.

**Mandei o lote para o pasto e o lote sumiu do confinamento. Perdi o histórico?**
Não. O ciclo está em "Histórico de Ciclos" e o lote continua o mesmo em Lotes.

**Por que a diária da lista é menor que o custo por cabeça-dia do fechamento?**
A diária da lista só tem alimentação. O fechamento soma sanidade, outros gastos e a diária operacional.

**Não vejo os custos no fechamento. É erro?**
Não. Seu perfil não tem acesso ao Financeiro.

**Não consigo trocar o lote do curral.**
Já há trato lançado. Feche o ciclo e abra outro para o lote novo.

**O sistema diz que o GMD é impossível.**
Confira o peso de entrada, o peso de saída e as datas. Mais de 5 kg por dia é erro de digitação.

**O curral mostra "entrada não registrada". O que é?**
O ciclo começou com o lote sem animais e eles entraram depois. Nesse caso o sistema não calcula a mortalidade do ciclo.
