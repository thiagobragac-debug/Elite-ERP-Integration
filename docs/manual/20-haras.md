# Haras

## O que faz

O Haras cuida da criação de cavalos: plantel, genealogia, acompanhamento das éguas, embriões, sêmen, potros e prazos das associações. É um módulo contratado à parte. O cavalo é o mesmo do Rebanho, sem segundo cadastro: com o Haras contratado, ele passa a ser visto no menu Haras.

Telas:

- **Haras > Painel** (`/haras/painel`): o que fazer hoje, os próximos partos e os prazos que vencem.
- **Haras > Plantel** (`/haras/plantel`): todos os cavalos, nas abas Todos, Garanhões, Doadoras, Matrizes, Receptoras, Potros, Lida e Saídas.
- **Ficha do cavalo** (`/haras/animal/...`): fotos, genealogia, reprodução, crias, saúde e casco, documentos, custos e histórico.
- **Haras > Reprodução** (`/haras/reproducao`): abas "Acompanhamento", "Prenhezes", "Embriões", "Sêmen" e "Estação de monta".
- **Haras > Potros** (`/haras/potros`): abas "Quadro", "Lista" e "Curva de crescimento".
- **Haras > Saúde** (`/haras/saude`): a mesma tela da Sanidade, só com os cavalos.
- **Haras > Registros** (`/haras/registros`): abas "Pendências", "Enviados", "Documentos" e "Prazos por associação".
- **Lida e Criação** (`/haras/separar`): define quem conta no Haras e quem continua na tropa.
- **Campo > "Controlar égua"**: o controle feito no celular, com ou sem sinal.

Quem tem acesso: quem tem "Haras" marcado no perfil, em **Administração**. Cada tela pede também a permissão do assunto:

| Tela                          | Permissão que também precisa |
| ----------------------------- | ---------------------------- |
| Painel                        | Animais ou Reprodução        |
| Plantel, Potros e Registros   | Animais                      |
| Reprodução e "Controlar égua" | Reprodução                   |
| Saúde                         | Sanidade                     |
| Guardar sêmen no estoque      | Reprodução e Estoque, lançar |

No Painel, quem não tem uma das permissões vê "Seu perfil não vê esta parte" no lugar do número.

## Antes de começar

1. **Módulo contratado**, em Administração, na assinatura.
2. **Fazenda** escolhida no menu e marcada com a criação de cavalos.
3. **Cavalos separados** em Lida e Criação.
4. **Raça e data de nascimento** no cadastro. A raça define os prazos da associação e o nascimento define quem é potro.
5. **Depósito** cadastrado em Estoque, se for guardar sêmen.

## Como usar

### Separar os cavalos em Lida e Criação

1. Em **Haras > Plantel**, toque em "Separar Lida e Criação".
2. Cada cavalo já vem com uma sugestão, pela função dele. Troque o que precisar.
3. Toque em "Confirmar".

"Criação" conta no Haras. "Lida" conta na tropa do plano. Cavalo sem escolha vale como Lida. Se passar do limite do Haras, a tela avisa e não deixa confirmar. Dá para trocar depois, pela mesma tela ou pelo campo "Fica em" do cadastro.

### Definir a função de cada um

O sistema decide sozinho: potro até 3 anos, depois matriz ou garanhão. Só **doadora** e **receptora** são escolhidas à mão, no campo "Papel no plantel" do cadastro. Castrar um garanhão tira o papel dele.

### Informar pais e avós

1. Na ficha, aba **Genealogia**. Pai e mãe cadastrados já vêm, com a família deles.
2. Quem é de fora entra em "Informar pais e avós", com nome e registro.

O sistema recusa mudar aqui a família de um pai ou mãe cadastrado: isso é feito na ficha dele.

### Lançar o controle da égua

1. Em **Haras > Reprodução**, toque em "Lançar controle", ou no botão da linha da égua. No celular, use **Campo > "Controlar égua"**.
2. Informe o maior folículo, o edema no útero, se ovulou e o que fez.
3. Se inseminou ou cobriu, escolha o garanhão. A cobertura é lançada junto.
4. Se o sêmen for do estoque, escolha qual e quantas doses. A baixa é automática. Sêmen fresco não baixa.
5. Toque em "Gravar controle".

Pelo Campo, a tela passa para a próxima égua do dia. Sem sinal, o controle fica no aparelho e sobe quando a conexão volta.

Para corrigir, exclua o controle na ficha da égua, aba **Reprodução**, e lance de novo. Excluir um controle com cobertura exclui a cobertura junto.

### Lançar o ultrassom da prenhez

1. Na linha da égua, toque em "Diagnosticar".
2. Escolha prenhe ou vazia e toque em "Gravar ultrassom".

Vale a partir de 14 dias. Antes disso o sistema recusa, a não ser que a pessoa tenha permissão de aprovação e confirme.

### Coletar, congelar e transferir embrião

1. Em **Reprodução > "Embriões"**, a doadora aparece sozinha no dia de coletar. Toque em "Coletar", ou em "Nova coleta".
2. Informe quantos embriões vieram. Cada um recebe um código, como E-26-01.
3. Na linha do embrião, transfira, congele ou descarte.
4. Na transferência, as receptoras prontas vêm primeiro. Fora do 4º ao 8º dia da ovulação, o sistema avisa e deixa confirmar. Égua prenhe ou ocupada não pode ser escolhida.

O laudo da transferência sai em PDF, para o veterinário assinar. "Desfazer a transferência" devolve o embrião. Excluir a coleta apaga os embriões dela.

### Lançar embrião comprado de fora

1. Em **Reprodução > "Embriões"**, toque em "Embrião comprado".
2. Escolha como chegou:
   - **Congelado**: fica guardado até você transferir.
   - **Fresco**: ao gravar, a transferência já abre.
   - **Já na receptora**: a égua veio prenhe. Cadastre a égua antes, em **Plantel**. A lista mostra éguas de 24 meses ou mais, sem prenhez.
3. Informe a doadora, o registro dela, a raça e o garanhão. A doadora fica só como mãe de fora: não entra no plantel nem conta no limite.
4. Informe de quem comprou, o valor e o pagamento. "Criar conta a pagar" lança a conta no Financeiro. "Já lancei no Financeiro" não cria outra.
5. Anexe a nota fiscal e o laudo, se já tiver. O que faltar aparece em **Registros > "Pendências"**, com o botão "Anexar".

O embrião comprado segue os mesmos passos do embrião da casa. O potro sai com a raça do embrião e com a doadora como mãe. A ficha dele mostra a origem e quanto o embrião custou.

Para desfazer, use "Excluir a compra" na linha do embrião. A conta a pagar em aberto sai junto. O sistema recusa se a conta já tem pagamento, se um embrião já foi transferido ou se a receptora tem lançamento depois da compra.

### Guardar sêmen

1. Em **Reprodução > "Sêmen"**, toque em "Guardar sêmen".
2. Informe o garanhão, as doses, o valor de cada uma e o depósito.

As doses entram no Estoque.

### Registrar o nascimento e acompanhar o potro

1. Em **Haras > Potros**, toque em "Registrar nascimento" e escolha a égua. Dê o nome do potro, se já tiver. Sem nome, ele aparece como CRIA, a mãe e o ano, até você dar o nome no cadastro.
2. O potro entra em "Ao pé da mãe". Use os botões do cartão para desmamar, começar a doma e atualizar a doma. O término entra em "Atualizar doma".

O peso é lançado no Campo, em "Pesar". A curva aparece com duas pesagens.

### Cumprir os prazos da associação

1. Em **Haras > Registros**, a aba "Pendências" mostra o que falta enviar e até quando.
2. Envie no site da associação. O sistema prepara a lista, mas não envia nada.
3. Volte e toque em "Marcar envio", ou em "Ver lista" quando são várias éguas. Informe o dia e, se tiver, o protocolo.

Marcou errado? Na aba "Enviados", desfaça: o item volta para as pendências. Animal que não vai a registro: escolha "Não vou enviar".

Raça sem prazo pronto: em "Prazos por associação", informe os prazos do regulamento. Sem isso o sistema não avisa.

### Usar o Painel

"Fazer hoje" junta as éguas no dia do próximo passo, o ultrassom das prenhes e os manejos de saúde e casco vencidos ou agendados. O atrasado vem primeiro. "Abrir" leva direto ao lançamento daquela égua. Ninguém preenche essa lista: a linha some quando o lançamento é feito.

### Tirar relatórios

Em **Relatórios**, categoria "Haras":

- **Estação de Monta do Haras**: cada égua com garanhão, último exame, parto previsto e próximo passo.
- **Plantel do Haras**: função, registro, pai, mãe e dono. Os cavalos da lida entram pelo filtro "Função".
- **Pendências de Registro**: o que falta enviar, um animal por linha.

### Cancelar o módulo

O Haras continua ligado até o fim do período já pago. Depois disso o menu some, ninguém lança nada dele e os cavalos voltam a contar na tropa. **Nada é apagado.** Os cavalos continuam no Rebanho e podem ser editados. Contratando de novo, tudo volta como estava. Se a tropa ficar acima do limite do plano, só não entra cavalo novo.

## Regras de cálculo

O dia da ovulação é o dia zero. Dele saem as datas:

| Passo                | Quando                               |
| -------------------- | ------------------------------------ |
| Coleta na doadora    | 7º ou 8º dia                         |
| Receptora pronta     | do 4º ao 8º dia da ovulação dela     |
| Ultrassom de prenhez | a partir do 14º dia                  |
| Parto previsto       | dias de gestação do cadastro da raça |

Sem ovulação lançada, conta do dia da cobertura. Na receptora, desconta a idade do embrião. Exemplo: ovulou em 01/10, a coleta é em 08/10 ou 09/10 e o ultrassom a partir de 15/10.

O valor do embrião comprado conta no custo da receptora durante a gestação e passa para o potro no dia do nascimento. Se nascerem dois, divide. Se a prenhez não vingar, fica na receptora, e a lista mostra a perda. Embrião guardado ainda não está no custo de nenhum animal. A compra não conta como coleta nos indicadores.

- **Estação:** de 1º de julho a 30 de junho.
- **Prenhez na estação:** éguas prenhes dividido por éguas cobertas. Exemplo: 11 de 18 são 61%.
- **Coberturas por prenhez:** cios cobertos com resultado dividido por prenhezes.
- **Égua parada:** sem controle nem cobertura nos últimos 45 dias. Sai do acompanhamento, e aparece ao marcar "Paradas".
- **Partos em 60 dias:** inclui o parto que passou do previsto e ainda não foi lançado.
- **Prazos da associação, no Painel:** o que já venceu e o que vence em até 60 dias.

Os dias são uma referência. Quem decide é o veterinário.

Já vêm com prazo pronto: Quarto de Milha, Paint Horse, Puro-Sangue Inglês e Mangalarga Marchador. Confira sempre no regulamento em vigor.

## O que este módulo envia e recebe de outros

| Ação                            | Módulo que muda   | O que muda                                | Como desfazer                       |
| ------------------------------- | ----------------- | ----------------------------------------- | ----------------------------------- |
| Separar em Criação              | Limite do plano   | O cavalo sai da tropa e conta no Haras    | Voltar para Lida                    |
| Guardar sêmen                   | Estoque           | Entram as doses no depósito               | Pelo Estoque                        |
| Inseminar com sêmen do estoque  | Estoque e custo   | Baixam as doses e o custo vai para a égua | Excluir o controle                  |
| Registrar nascimento            | Rebanho           | Cria o animal, com pai, mãe e dono da mãe | Excluir o parto na estação de monta |
| Lançar vacina ou casco em Saúde | Sanidade e Painel | A linha some de "Fazer hoje"              | Excluir o manejo                    |
| Prazo, parto ou égua do dia     | Sino              | Aparece o aviso, com atalho para a tela   | Some quando o lançamento é feito    |

## O que foi testado

| Assunto                                                 | Como foi conferido | Onde está a prova                                                          | Situação |
| ------------------------------------------------------- | ------------------ | -------------------------------------------------------------------------- | -------- |
| Contratar, limite, Lida e Criação                       | Cenário de banco   | `cenario_especies_etapa7_parte1.sql`                                       | testado  |
| Plantel, ficha, genealogia e arquivos                   | Cenário e teste    | `cenario_especies_etapa7_parte2.sql`, `FichaDoCavalo.test.tsx`             | testado  |
| Controle, cobertura, ultrassom e parto                  | Cenário e teste    | `cenario_especies_etapa7_parte3.sql`, `Reproducao.test.tsx`                | testado  |
| Embriões, receptoras e sêmen                            | Cenário e teste    | `cenario_especies_etapa7_parte4.sql`, `Embrioes.test.tsx`                  | testado  |
| Embrião comprado de fora                                | Cenário e teste    | `cenario_especies_etapa7_embriao_comprado.sql`, `EmbriaoComprado.test.tsx` | testado  |
| Potros, registros, prazos e avisos                      | Cenário e teste    | `cenario_especies_etapa7_parte5.sql`, `PotrosERegistros.test.tsx`          | testado  |
| Painel e relatórios                                     | Teste automático   | `PainelDoHaras.test.tsx`, `src/hooks/report-handlers/haras.test.ts`        | testado  |
| Usar tudo, cancelar e contratar de novo sem perder nada | Cenário de banco   | `cenario_especies_etapa7_parte6.sql`                                       | testado  |
| Telas do Haras com o banco em uso, só consulta          | Uso pelas telas    | Conta de teste 1224, em 26/12/2026                                         | testado  |
| Lançar pelas telas, no banco em uso (lista abaixo)      | Uso pelas telas    | Conta de teste 1224, em 26/12/2026                                         | testado  |

Os cenários ficam em `supabase/tests`. Todos rodaram no banco em uso, desfeitos no fim, em 25 e 26/12/2026.

Lançados pelas telas: controle da égua pelo escritório e pelo Campo, inseminação com dose do estoque, ultrassom, congelar embrião, excluir controle com cobertura, nascimento, nome do potro, desmama, doma, envio do registro e desfazer, prazo de outra raça, foto, documento, genealogia, guardar sêmen, modelo do calendário sanitário, casqueamento, transferência de embrião e desfazer, troca entre Lida e Criação, compra de embrião congelado, fresco e já na receptora, nota e laudo anexados, papel dispensado, conta a pagar, exclusão da compra e nascimento do potro de embrião comprado.

## Limites e pendências

- Os dias da coleta, da receptora e do ultrassom ainda precisam da confirmação de um veterinário de reprodução equina.
- Embrião comprado: importação de outro país e devolução da receptora a quem vendeu não têm tela.
- Fotos e documentos precisam de sinal. Só o controle da égua tem fila sem sinal.
- O mesmo adicional não pode ser contratado duas vezes. Quem passar do limite precisa de um pacote de animais do Haras.
- Cocheiras, hospedagem de cavalo de terceiro e venda de cobertura ou de embrião não existem ainda.
- O sistema não envia nada à associação.
- A transferência de um embrião comprado, da lista até a receptora, foi testada por cenário. Pela tela falta uma receptora no dia certo.

## Dúvidas comuns

**O menu Haras não aparece. Por quê?** O módulo não está contratado, o período pago acabou ou o seu perfil não tem "Haras" marcado.

**Onde foram parar os cavalos do Rebanho?** Com o Haras contratado, saem do seletor do Rebanho e ficam em **Haras > Plantel**. No Campo continuam na lista.

**A égua não aparece em "Fazer hoje".** O próximo passo dela é outro dia, ou ela está em "Paradas". Lance um controle e ela volta.

**O prazo de uma raça não aparece.** A raça está sem prazo. Informe em **Registros > "Prazos por associação"**.

**Receptora e potro contam no limite?** Sim, são animais do plantel. Embrião não conta.
