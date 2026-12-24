# Sanidade

## O que faz

A Sanidade guarda tudo o que foi aplicado ou agendado no rebanho: vacina, vermífugo, medicamento e cirurgia. Cada manejo realizado dá baixa no estoque, lança o custo no animal e abre o prazo de carência. O módulo também cuida do calendário sanitário, dos protocolos com várias etapas, dos casos clínicos, das reservas de produto, das receitas do veterinário e da conta a pagar do serviço.

Telas:

- **Bovinocultura > Sanidade** (`/bovinocultura/sanidade`): lista de manejos, painel de resumo e todos os botões do módulo.
- **"Calendário"** (janela na tela Sanidade): itens que a fazenda precisa cumprir, pendências e cobertura.
- **"Casos clínicos"** (janela): doenças abertas e encerradas, morbidade e mortalidade por lote.
- **"Reservas e receitas"** (janela): produto separado para um uso futuro e receitas veterinárias.
- **"Protocolos"** (janela "Central de Protocolos"): modelos com várias etapas, para aplicar em um animal ou lote.
- **"Sessão de curral"** (janela): leitura de brincos em sequência, com vacina e peso no mesmo passo.
- **Campo > "Manejo (vacina e remédio)"** (`/bovinocultura/campo`): lançamento simples no celular, inclusive sem sinal.
- **"Manejo Rápido"** (na tela Animais e no dossiê do animal), aba "Sanitário": lançamento de um animal.

Quem tem acesso:

| Perfil padrão       | Ver | Lançar e editar | Excluir | Aprovar exceção |
| ------------------- | --- | --------------- | ------- | --------------- |
| Proprietário        | sim | sim             | sim     | não             |
| Gerente da Fazenda  | sim | sim             | não     | não             |
| Capataz / Vaqueiro  | sim | sim             | não     | não             |
| Veterinário         | sim | sim             | não     | não             |
| Administrador geral | sim | sim             | sim     | sim             |

"Aprovar exceção" é o que permite reduzir uma carência ou excluir um manejo com carência em curso. Nenhum perfil padrão tem essa permissão em Bovinocultura; o administrador pode criar um perfil que tenha.

Plano: a tela aparece quando o plano inclui a parte de Sanidade da Bovinocultura.

Com "todas as fazendas" escolhido no topo, a tela só consulta. Os botões de lançar ficam apagados, com a dica "Selecione uma fazenda para lançar".

## Antes de começar

1. **Fazenda** escolhida no topo.
2. **Animais** cadastrados, com lote e peso atual. Sem peso, a dose por 100 kg ou por 50 kg não pode ser calculada.
3. **Produtos** no estoque com a finalidade de sanidade. No cadastro do produto informe:
   - carência de abate e de leite;
   - se exige veterinário e se exige receituário;
   - a apresentação (quanto vem no frasco), para o sistema converter ml em frasco;
   - a faixa de uso (sexo, idade, prenhez), se houver restrição.
4. **Depósito** da mesma fazenda, com saldo e lote do frasco lançados na entrada.
5. **Veterinário responsável**, se o produto exigir. Dá para cadastrar na hora, dentro do manejo.
6. **Prestador do serviço** (fornecedor), se for gerar conta a pagar.

## Como usar

### Registrar um manejo realizado

Onde: **Sanidade > "Novo registro"**. Abre "Novo Registro Sanitário", em três etapas.

**Etapa "1. Contexto & Alvos"**

1. Preencha "Título / Descrição" (obrigatório).
2. Se a fazenda tem calendário, escolha "Item do calendário sanitário (opcional)". Isso liga o manejo ao item e melhora a conta de cobertura.
3. Escolha "Tipo de Manejo": Vacina, Vermífugo / antiparasitário, Medicamento (tratamento) ou Cirurgia / procedimento.
4. Informe "Data do Manejo" (obrigatória) e deixe "Status" em Realizado.
5. Escolha o alvo: "Animal (Foco Individual)" ou "Lote (Foco Coletivo)". Animais em quarentena também podem ser tratados.
6. No tratamento de um animal, o campo "Caso clínico (por que está tratando)" permite não registrar, abrir um caso novo ou continuar um caso aberto.

**Etapa "2. Fármacos / Procedimento"**

1. Em "Fármacos / Insumos", toque em "Adicionar Item" ou use o leitor de código de barras.
2. Escolha o insumo e o "Depósito de Saída". O sistema sugere o depósito com maior saldo.
3. Informe a dose. Use "Dose por animal" (exemplo: 5 ml) ou "Dose por 100 kg PV" (exemplo: 2 ml para cada 100 kg de peso vivo).
4. Escolha a via e o "Lote (Fab.)". O sistema propõe o lote que vence primeiro e não deixa escolher lote vencido.
5. Confira na tela o total, o custo e o saldo do depósito antes e depois.
6. Se houver reserva ativa para aquele produto, escolha usar a reserva ou "Sem reserva (usa o disponível)".

**Etapa "3. Carência & Alertas"**

1. Confira "Carência Abate (Dias)" e "Carência Leite (Dias)". Já vêm com o maior prazo entre os produtos.
2. Na vacina, preencha "Reforço Agendado (Dias)" para deixar o reforço marcado.
3. Informe "Veterinário responsável", "Aplicador / Auxiliar" e "Nº Receituário Agronômico / Veterinário" quando o produto exigir.
4. Se houve cobrança, preencha "Custo do serviço (R$, opcional)", "Prestador do serviço (opcional)" e "Vencimento da conta a pagar".
5. Toque em "Salvar Registro".

O que o sistema grava, tudo de uma vez:

- o manejo e a dose de cada animal;
- a saída do estoque, no custo médio que valia na data do manejo;
- o custo no animal, com o serviço dividido em partes iguais;
- o bloqueio de carência;
- o reforço pendente, se for vacina com dias de reforço;
- a conta a pagar, se houver custo de serviço, vencimento e permissão no Financeiro.

Em manejo de lote, entram os animais que estavam no lote **na data do manejo**, não os que estão hoje.

O que ele recusa, e por quê:

| Situação                                                    | Motivo                                                        |
| ----------------------------------------------------------- | ------------------------------------------------------------- |
| Sem produto, sem dose ou sem alvo                           | Não há o que baixar nem em quem                               |
| Data futura com status Realizado                            | Ainda não aconteceu; use Pendente                             |
| Frasco ou lote vencido                                      | Produto vencido não pode ser aplicado                         |
| Dose por peso em animal sem peso                            | Não há como calcular                                          |
| Dose que fala em kg sem dar para ler a conta ("1 ml 50 kg") | Escreva "1 ml/50 kg" ou "1 ml por 50 kg"                      |
| Produto que exige veterinário ou receita, sem o dado        | Exigência do cadastro do produto                              |
| Receita vencida, cancelada ou sem quantidade                | A receita não cobre a aplicação                               |
| Total maior que o disponível no depósito                    | O estoque não fica negativo e a reserva de outro é respeitada |
| Animal vendido, morto ou abatido antes da data              | O animal já não estava no rebanho                             |
| Data em período do rebanho já fechado                       | O mês fechado não muda                                        |
| Antibiótico ou antiparasitário lançado como Vacina          | Tipo errado; escolha Medicamento ou Vermífugo                 |
| Caso clínico novo sem doença                                | O caso precisa de nome                                        |

Se o animal está fora da faixa de uso do produto (sexo, idade ou prenhez), a tela pergunta "Aplicar assim mesmo". Se confirmar, isso fica escrito na observação.

O formulário guarda um rascunho. Se fechar sem querer, abra de novo e os dados voltam.

### Agendar e depois confirmar

1. Em "Novo registro", deixe o "Status" em Pendente e informe a data prevista. O estoque não muda.
2. No dia, abra o manejo por "Editar" na lista.
3. Troque o "Status" para Realizado, confira a dose, o depósito e a data, e toque em "Salvar Alterações".

Ao confirmar, o sistema aplica só nos animais escolhidos que continuam no rebanho, baixa o estoque e abre a carência. Pendente com data passada aparece como "Atrasado".

Manejo criado por protocolo reprodutivo não é confirmado aqui. Na lista aparece "Abrir protocolo (a baixa é feita pela etapa do protocolo)".

Confira o depósito antes de confirmar. Se ele ficar em branco, o sistema usa o depósito mais antigo da fazenda, não o de maior saldo.

### Corrigir um manejo já realizado

Use "Editar". Pode mudar data, veterinário, observações, carência para mais e dados do serviço.

Não pode mudar status, animal, lote, produto nem dose. Nesses casos, exclua e lance de novo.

Diminuir a carência só é aceito de quem tem permissão de aprovação, com o motivo escrito em "Observações".

### Excluir um manejo

1. Na lista, toque em "Excluir" e confirme.

O sistema devolve o produto ao estoque pelo custo original (com a data de hoje), devolve o consumo da receita e da reserva, tira o custo dos animais, cancela os reforços ainda pendentes e cancela a conta a pagar do serviço que estiver em aberto. Reforço já realizado permanece.

Recusas:

- quem não tem permissão de excluir;
- manejo com carência de abate ainda correndo, sem permissão de aprovação;
- conta a pagar do serviço já paga. Estorne o pagamento no Financeiro primeiro.

### Aplicar em vários animais no tronco

Onde: **Sanidade > "Sessão de curral"**.

1. Confira "Data da sessão" e "Responsável".
2. Preencha o manejo (título), o produto e a dose por animal. Use "Outro manejo na sessão" se for aplicar mais de um produto.
3. Leia ou digite o brinco e aperte Enter. Vale o visual ou o eletrônico.
4. Se quiser, digite o peso em "Peso agora (kg), opcional".
5. Repita para cada animal. Para tirar um, use o botão de desfazer ao lado do brinco.
6. Toque em "Encerrar sessão (n)". Só aqui os dados são gravados.

A sessão recusa brinco repetido, brinco não encontrado, animal já baixado e animal comprado que ainda não chegou. Se existirem dois animais vivos com o mesmo brinco, a tela pede para escolher. Sem sinal, a sessão fica guardada no aparelho e sobe depois.

### Lançar pelo celular, no campo

Onde: **Campo > "Manejo (vacina e remédio)"**.

1. Escolha os animais.
2. Escolha o tipo (Vacina, Vermífugo, Tratamento), o produto, a dose, a carência, o lote e a validade.
3. Toque em "Registrar em N animais".

Sem sinal, o manejo entra na fila do aparelho. Ao voltar o sinal, é enviado uma única vez, mesmo que o envio seja repetido.

### Lançar um animal pelo dossiê

Em **Animais** ou no dossiê do animal, abra "Manejo Rápido", aba "Sanitário". Preencha Tipo, Data, Título, Fármaco / Produto, Depósito, Dose e, se precisar, lote do frasco, validade, via, carência e observações. Toque em "Registrar Manejo Sanitário".

### Gerar ou desfazer a conta a pagar do serviço

No manejo novo:

1. Na etapa 3, preencha o custo do serviço, o prestador e o "Vencimento da conta a pagar".
2. Salve. A conta é criada em seguida.

O vencimento vem com a data do manejo. Apague a data se não quiser lançar a conta.

Se o manejo foi salvo mas a conta não, o aviso diz isso. O manejo continua válido. Abra-o em "Editar" e use "Gerar conta a pagar". Quem não tem permissão de escrever no Financeiro (Capataz e Veterinário, por exemplo) registra o manejo, mas não cria a conta.

A conta nasce pendente, na categoria "Serviços veterinários", com emissão na data do manejo. Existe no máximo uma por manejo.

Para desfazer, abra o manejo em "Editar" e toque em "Desfazer conta a pagar". Conta já paga é recusada.

### Montar o calendário sanitário

Onde: **Sanidade > "Calendário"**.

1. Toque em "Novo item".
2. Preencha "Nome" e "Texto do manejo" (obrigatórios). O texto é usado para reconhecer manejos antigos pelo título.
3. Se possível, ligue ao "Produto do estoque". A conta fica mais segura do que pelo texto.
4. Defina quem precisa: categoria, sexo, idade mínima e máxima.
5. Defina "Repetir a cada (dias)". Vazio significa dose única.
6. Marque os meses de campanha, "Obrigatória" e "Bloqueia embarque", se for o caso.
7. Toque em "Adicionar ao calendário".

Há "Modelos sugeridos" para cria, recria e engorda. Eles entram desativados, para o veterinário revisar antes de ativar. Não são calendário oficial.

Em "Pendências", cada linha mostra item, lote e situação:

- **Fora do prazo** e **Vencida**: passou da data;
- **Sem registro**: nunca foi aplicada;
- **A vencer**: vence nos próximos 30 dias.

"Agendar para estes animais" cria um manejo pendente só para os animais daquela linha.

Quando "Bloqueia embarque" está marcado, o romaneio recusa o animal que está devendo o item. A liberação exige justificativa de pelo menos 10 letras, de quem lança em Sanidade.

### Usar protocolos com várias etapas

Onde: **Sanidade > "Protocolos"**.

Aplicar um modelo:

1. Em "Modelos Ativos", escolha o protocolo e toque em "Aplicar Protocolo".
2. Escolha animal ou lote e a "Data de Início (D0)".
3. Confira o produto de cada etapa, o depósito, o lote do frasco, o veterinário e quem aplicou.
4. Toque em "Confirmar Aplicação".

A etapa do dia zero, com data de hoje ou anterior, entra como realizada e baixa o estoque. As outras entram como pendentes, para confirmar no dia. Se uma etapa falhar, nada é gravado.

Criar um modelo: "Novo protocolo", nome, categoria e etapas (dia, medicamento, dose, via). Etapa sem produto do estoque precisa da marca "Sem baixa de estoque" e da carência. Modelo do sistema não pode ser apagado; ao editar, o sistema cria uma cópia sua.

### Acompanhar casos clínicos

Onde: **Sanidade > "Casos clínicos"**.

1. O caso é aberto no manejo de tratamento de um animal, com doença, gravidade (Leve, Moderada, Grave) e sintomas.
2. A cada novo tratamento, escolha continuar o caso aberto.
3. Para terminar, toque em "Encerrar caso", escolha Curado ou Crônico, informe a data e toque em "Confirmar desfecho".

Se o animal morrer ou for descartado, o caso fecha sozinho na baixa do animal.

A parte "Morbidade e mortalidade por lote" mostra cabeças, morbidade, mortalidade, retratamento e custo por caso. O período inicial é de 90 dias.

### Reservar produto

Onde: **Sanidade > "Reservas e receitas" > "Reservas de estoque"**.

1. Escolha produto, depósito e quantidade.
2. Se quiser, ligue a um lote, à origem (protocolo, campanha, manejo planejado, outro) e à data prevista.
3. Toque em "Reservar".

A reserva não muda o saldo físico. Ela diminui o que está disponível para outras saídas. Ao usar no manejo, ela é consumida. Para soltar, toque em "Liberar".

### Cadastrar receita veterinária

Na mesma janela, em "Receitas veterinárias": produto, "Nº da receita", veterinário, CRMV, emissão, validade e, se houver, "Qtd. autorizada". Toque em "Cadastrar receita".

O número não pode se repetir para o mesmo produto e a validade não pode ser anterior à emissão. Cada manejo desconta da quantidade autorizada. Para invalidar, use "Cancelar".

### Consultar e exportar

- As abas "Manejos Sanitários" e "De protocolos" separam as origens.
- A busca é por protocolo ou fármaco. "Filtros Avançados" filtra por tipo, status, bloqueados, período e duração da carência.
- "Detalhes" abre o dossiê do manejo.
- "Exportar" gera Excel (.CSV), Excel (.xlsx) ou PDF com tudo o que o filtro alcança, até 20.000 linhas.

## Regras de cálculo

**Dose por peso.** Dose do animal = quantidade × peso atual ÷ peso de referência.
Exemplo: "1 ml/50 kg" em animal de 300 kg = 1 × 300 ÷ 50 = 6 ml. O peso vem da última pesagem. A tela avisa quando ela tem mais de 60 dias.

**Conversão para o estoque.** Se o estoque é em frasco, o sistema usa a apresentação do cadastro.
Exemplo: 10 animais × 5 ml = 50 ml. Frasco de 500 ml: baixa de 0,1 frasco.

**Custo do manejo.** Quantidade × custo médio do depósito na data do manejo. Produto de terceiro guardado na fazenda sai com custo zero.

**Custo do serviço.** Valor ÷ número de animais. Exemplo: R$ 300,00 em 20 animais = R$ 15,00 por animal.

**Carência do manejo.** Vale o maior prazo entre o informado, o do produto e o da via de aplicação.

**Fim da carência.** O animal fica bloqueado até a data do manejo mais os dias, inclusive. Exemplo: 35 dias a partir de 10/01 bloqueia até 14/02. Em 15/02 está livre.

**Carência pela dieta.** Se a dieta tem ingrediente com carência, o prazo conta do último dia em que o animal comeu.

**Embarque.** O romaneio compara a carência com a data do embarque. Para abate, a carência sempre bloqueia. Na venda de animal vivo, a tela avisa e pede confirmação; só bloqueia se essa opção estiver ligada em Configurações.

**Reforço.** Data prevista = data do manejo + dias de reforço.

**Cobertura do calendário.** (animais que precisam − animais pendentes) ÷ animais que precisam × 100. Exemplo: 200 precisam, 30 estão pendentes: 170 ÷ 200 = 85%. Pendentes são os sem registro e os vencidos.

**Casos clínicos por lote.**

- Morbidade = animais com caso ÷ cabeças do lote.
- Retratamento = casos com mais de um manejo ÷ casos.
- Custo por caso = custo dos manejos dos casos ÷ casos.

As cabeças incluem quem está no lote e quem já saiu dele, em todo o período.

**Cartões do topo.** "Cobertura Sanitária", "Aplicações (Mês)" (manejos realizados no mês), "Custo Sanitário / UA" (custo do mês por unidade animal) e "Em Carência Ativa" (animais bloqueados hoje).

## O que este módulo envia e recebe de outros

| Ação                                   | Módulo que muda      | O que muda                                           | Como desfazer                                      |
| -------------------------------------- | -------------------- | ---------------------------------------------------- | -------------------------------------------------- |
| Registrar ou confirmar manejo          | Estoque              | Saída do produto pelo custo da data                  | Excluir o manejo                                   |
| Registrar ou confirmar manejo          | Animais e custos     | Custo sanitário do animal, na fase em que ele estava | Excluir o manejo                                   |
| Registrar produto com carência         | Romaneio de embarque | Animal bloqueado para abate                          | Esperar o prazo ou excluir o manejo, com aprovação |
| Carência de leite                      | Reprodução           | Aviso "Leite em descarte"                            | Excluir o manejo                                   |
| Custo do serviço com vencimento        | Financeiro           | Conta a pagar pendente                               | "Desfazer conta a pagar"                           |
| Item do calendário "Bloqueia embarque" | Romaneio de embarque | Animal devendo o item é recusado                     | Aplicar o manejo ou liberar com justificativa      |
| Reservar produto                       | Estoque              | Menor saldo disponível; saldo físico igual           | "Liberar"                                          |
| Baixa de animal por morte (Animais)    | Sanidade             | Caso clínico aberto é encerrado                      | Estornar a baixa em Animais                        |
| Etapa de protocolo reprodutivo         | Sanidade             | Cria o manejo do hormônio aplicado                   | Corrigir pela etapa, em Reprodução                 |
| Aborto registrado (Reprodução)         | Sanidade             | Pode abrir caso e agendar exame                      | Excluir o manejo agendado                          |
| Dieta com ingrediente de carência      | Romaneio e carência  | Animal bloqueado após o último trato                 | Esperar o prazo ou estornar o trato                |
| Fechamento do rebanho (Animais)        | Sanidade             | Não aceita lançamento em mês fechado                 | Reabrir o período                                  |

## O que foi testado

| Assunto                                                     | Como foi conferido | Onde está a prova                                                                              | Situação    |
| ----------------------------------------------------------- | ------------------ | ---------------------------------------------------------------------------------------------- | ----------- |
| Saída de estoque, custo e carência herdada                  | Uso pelas telas    | `docs/analise-2026-12-23/levantamento/05-testes-ao-vivo.md`                                    | testado     |
| Regras do manejo, dose, exclusão e carência                 | Cenário de banco   | `supabase/tests/cenario_lote3_sanidade_reproducao.sql`                                         | testado     |
| Leitura da dose por peso e recusa de texto dúbio            | Teste automático   | `src/utils/dose.test.ts`                                                                       | testado     |
| Receita e reserva, inclusive devolução na exclusão          | Cenário de banco   | `supabase/tests/cenario_est29_reserva_receita.sql`                                             | testado     |
| Calendário: pendências, vínculo e cobertura                 | Cenário de banco   | `cenario_calendario_sanitario.sql`, `cenario_pct32_cobertura_por_item.sql`                     | testado     |
| Bloqueio de embarque por item do calendário e carência      | Cenário de banco   | `cenario_san09_embarque.sql`                                                                   | testado     |
| Carência na data do embarque                                | Cenário de banco   | `cenario_lote14_ano_da_fazenda.sql`                                                            | testado     |
| Carência vinda da dieta                                     | Cenário de banco   | `cenario_lote14_rebanho_e_estoque.sql`                                                         | testado     |
| Etapa sem baixa, validade, lote e caso clínico              | Cenário de banco   | `cenario_pct21_sanidade.sql`                                                                   | testado     |
| Reforço da vacina                                           | Cenário de banco   | `cenario_pct32_reforco.sql`                                                                    | testado     |
| Conta a pagar do serviço, sem duplicar, recusa se paga      | Cenário de banco   | `cenario_pct32_servico_conta_pagar.sql`                                                        | testado     |
| Desfazer a conta do veterinário                             | Uso pelas telas    | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md`                                            | testado     |
| Painel de resumo                                            | Cenário de banco   | `cenario_pct32_sanidade_painel.sql`                                                            | testado     |
| Sessão de curral: repetido, não encontrado, encerrar        | Teste automático   | `CurralSessaoModal.test.tsx`, `curralSessao.test.ts` (em `src/pages/Bovinocultura/components`) | testado     |
| Tela: atrasado, botões apagados, filtros, aplicar protocolo | Teste automático   | `src/pages/Bovinocultura/HealthManagement.test.tsx`                                            | testado     |
| Regra da etapa do protocolo (produto ou sem baixa)          | Teste automático   | `src/utils/sanidadeProtocolo.test.ts`                                                          | testado     |
| Gravar um protocolo sanitário novo pela tela                | Nunca testado      | Não há prova                                                                                   | não testado |
| Bastão e leitor de brinco reais                             | Nunca testado      | `docs/manual/19-registro-de-testes.md`                                                         | não testado |

Os cenários dos 14 lotes foram rodados em 24/12/2026. Os cenários mais antigos (`pct`, `est`, `san`) existem e cobrem o assunto, mas não foram repetidos nessa data.

## Limites e pendências

- **Reforço em edição:** o campo "Reforço Agendado (Dias)" aparece ao editar, mas o reforço só é criado em manejo novo e já realizado. Ao confirmar um pendente, agende o reforço à mão.
- **Depósito na confirmação:** sem depósito informado, a confirmação usa o depósito mais antigo da fazenda.
- **Reservas com "todas as fazendas":** a lista de depósitos só aparece com uma fazenda escolhida.
- Reduzir carência ou excluir manejo em carência depende de um perfil com permissão de aprovação.
- O sistema não define o calendário oficial do seu estado. Quem define é o veterinário.
- Leitura por bastão e balança real não foi testada em campo.

## Dúvidas comuns

**Lancei a dose errada. Como corrijo?**
Exclua o manejo e lance de novo. O estoque e o custo voltam ao que eram.

**O manejo está "Pendente". O estoque já baixou?**
Não. Só baixa quando vira Realizado.

**O animal está livre no próprio dia em que a carência termina?**
Não. O último dia ainda é bloqueado. Ele fica livre no dia seguinte.

**Tratei o lote ontem e hoje entrou um animal novo. Ele aparece como tratado?**
Não. Vale quem estava no lote na data do manejo.

**Salvei o manejo e a conta do veterinário não apareceu no Financeiro.**
Verifique se havia vencimento preenchido e se o seu usuário lança no Financeiro. Quem tem permissão pode abrir o manejo e usar "Gerar conta a pagar".

**O sistema não deixa excluir um manejo.**
As causas são: falta de permissão, carência em curso ou conta do serviço já paga.

**Posso vender animal vivo em carência?**
Sim, com aviso e confirmação, a menos que a fazenda tenha ligado o bloqueio em Configurações. Para abate, nunca.

**Reservei 10 frascos e o saldo não mudou.**
É assim mesmo. A reserva muda o disponível, não o saldo físico.
