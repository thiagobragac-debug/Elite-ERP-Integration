# Financeiro

## O que faz

O Financeiro guarda tudo o que a fazenda tem a pagar e a receber, o dinheiro que entrou e saiu de cada conta e o resultado do negócio. Uma parte dos títulos é lançada aqui, na mão. A outra parte nasce sozinha em outros módulos: compra de gado, nota de entrada, romaneio de venda, frota, financiamento. O módulo também confere o extrato do banco, controla crédito rural, adiantamentos e contas que se repetem, e prepara os números para o contador (livro caixa, DRE e LCDPR).

Telas do menu **Financeiro**:

- **Painel** (`/financeiro/intelligence`): saldo, resultado de caixa, quanto tempo o caixa aguenta, riscos e custo por lote.
- **Fluxo de Caixa** (`/financeiro/fluxo`): o que entrou e saiu, o que está para vencer e o saldo projetado.
- **Resultado (DRE)** (`/financeiro/dre`): lucro ou prejuízo do período, por competência ou por caixa.
- **Contas Bancárias** (`/financeiro/contas`): bancos, caixa em dinheiro, extrato e transferências.
- **Contas a Pagar** (`/financeiro/pagar`): despesas, pagamentos, estornos, anexos e rateio.
- **Contas a Receber** (`/financeiro/receber`): receitas, recebimentos e inadimplência.
- **Adiantamentos** (`/financeiro/adiantamentos`): dinheiro recebido ou pago antes do título.
- **Conciliação Bancária** (`/financeiro/conciliacao`): extrato do banco contra o sistema.
- **LCDPR** (`/financeiro/lcdpr`): livro caixa do produtor rural.

Telas ligadas ao Financeiro, fora desse menu:

- **Crédito Rural** (`/financeiro/credito-rural`): não está no menu. Abre pela busca rápida ou pelo botão **"Crédito rural"** em Contas Bancárias.
- **Administração > Aprovações** (`/aprovacoes`): títulos que esperam decisão. Quem só aprova, sem ser administrador, vê "Aprovações" direto no menu principal.
- **Administração > Configurações > Financeiro** (`/admin/configuracoes`): abas "Períodos Contábeis" e "Categorias Financeiras".
- **Administração > Configuração fiscal** (`/admin/configuracao-fiscal`): regras de Funrural, adiantamentos e LCDPR.
- **Administração > Contabilidade** (`/admin/contabilidade`): arquivo de lançamentos para o contador.

Atalhos: **Alt+3** abre o Financeiro e **Alt+P** abre Contas a Pagar.

Quem tem acesso:

- Vale a soma de duas coisas: a permissão do perfil e o que o plano contratado inclui. Uma tela fora do plano não aparece.
- Bancos, conciliação e crédito rural têm permissão própria, separada da de contas a pagar e a receber.
- **Pagar ou receber** exige a permissão de baixa. **Estornar** e **ajustar saldo** exigem a permissão de estorno. As duas são separadas da permissão de lançar.
- Quem só pode ver o Financeiro enxerga a lista, o "Dossiê" e os "Anexos". Os botões de lançar e pagar não aparecem nas telas de contas.

Com "Todas as fazendas" escolhido no menu, as telas só consultam. Para lançar, escolha uma fazenda.

## Antes de começar

1. **Fazenda** escolhida no menu.
2. **Conta bancária ou caixa** cadastrada, com o saldo inicial certo e a data em que ele valia.
3. **Fornecedores e clientes** cadastrados. A chave PIX do fornecedor aparece na hora de lançar.
4. **Categorias (plano de contas)**. Dentro do lançamento existe o botão **"Carregar plano de contas rural padrão"**, que cria uma lista pronta.
5. **Centros de custo**, se quiser ver o resultado por destino do gasto. Dá para criar na hora, no próprio lançamento.
6. **Regra de aprovação**, se a fazenda quer que valores altos passem por alguém antes do pagamento.
7. **Configuração fiscal** preenchida com a ajuda do contador, se for usar o LCDPR.

## Como usar

### Lançar uma conta a pagar ou a receber

Onde: **Contas a Pagar > "Nova conta"** ou **Contas a Receber > "Nova receita"**. O formulário tem três passos.

**Passo 01**

1. "Descrição" (obrigatória).
2. "Valor (R$)" (obrigatório). Maior que zero e até R$ 999.999.999.
3. "Data do documento". Define o mês do resultado (a competência). Se ficar vazia, vale o dia do lançamento.
4. "Vencimento" (obrigatório). Entre os anos 2000 e 2100.
5. "Linha digitável do boleto", só em contas a pagar. Cole a linha e o sistema confere os dígitos e preenche valor, vencimento e documento. Só vale para conta à vista, sem parcelas.
6. "Nº do documento (NF-e, contrato, CPR, boleto)".

**Passo 02**

1. "Fornecedor" ou "Cliente".
2. "Categoria (plano de contas)". Se a categoria não existe, digite o nome e crie na hora.
3. "Centro de custo (destino do gasto)".
4. Forma de pagamento ou recebimento: Boleto, PIX, Transferência, Cartão, Dinheiro ou Faturado. Com PIX aparece **"Copiar PIX do fornecedor"**, quando a chave está no cadastro.
5. "Lote", opcional. Liga o gasto a um lote de animais.
6. "Parcelas", de 1 a 120. Escolha **"Dividir o valor total"** ou **"Repetir o valor todo mês"**.
7. "Condição em dias", opcional. Exemplo: `0/30/60`, em que 0 é a entrada. Os dias contam a partir da data do documento.

**Passo 03**

1. Em "Situação", escolha **"A pagar"** ou **"Já foi pago"** (no recebimento: "A receber" ou "Já foi recebido").
2. Em "Já foi pago", informe "Conta bancária / caixa" e "Data em que foi pago". A data não pode ser futura.
3. Clique em **"Registrar Despesa"** ou **"Registrar Receita"**.

O que o sistema grava: um título para cada parcela. Se já foi pago, grava também a baixa e o movimento no extrato da conta.

O que ele recusa:

- Título parcelado marcado como já pago. Lance e depois baixe cada parcela.
- Data de pagamento futura.
- Linha digitável com dígito errado.
- Lançamento com data de documento em mês fechado.

Bom saber:

- Se a internet cair e você enviar de novo, o título não duplica.
- Se o título for gravado mas o pagamento falhar, o título fica em aberto. O sistema avisa. Pague depois pela lista, não lance outra vez.
- O formulário guarda um rascunho do que você digitou.

Para corrigir: **"Editar"**, enquanto estiver em aberto. Se já foi pago, estorne primeiro.

### Encontrar um título na lista

1. A tela abre na aba **"Pendentes"**. As outras são "Todas Contas" e "Pagas" (em receber: "Todas Receitas" e "Recebidas").
2. A busca procura na descrição, no documento e no nome do parceiro.
3. **"Filtros Avançados"** filtra por status, teto de valor e período de vencimento. O teto vai até R$ 1.000.000. No máximo, ele não filtra nada.
4. **"Exportar"** baixa em CSV, Excel (.xlsx) ou PDF tudo o que está no filtro, até 10 mil linhas.

Situações na lista:

| Situação                | O que quer dizer                   |
| ----------------------- | ---------------------------------- |
| EM ABERTO               | ainda não venceu                   |
| ATRASADO (ou EM ATRASO) | venceu e não foi baixado           |
| PAGO (ou RECEBIDO)      | quitado                            |
| CANCELADO               | não vale mais, mas o registro fica |
| "Parcial: X de Y"       | uma parte já foi paga              |

Os cartões do topo mostram o total em aberto, o vencido, o que vence em 30 dias e o que foi baixado no mês.

### Pagar ou receber um título

Onde: ação **"Liquidar"** em Contas a Pagar ou **"Baixar"** em Contas a Receber.

1. "Pago com a conta" (ou "Recebido na conta"). Obrigatório.
2. "Data do pagamento". Obrigatória e não pode ser futura.
3. "Valor pago agora (R$)". **Em branco, quita o título inteiro.** Um valor menor registra um pagamento parcial.
4. "Juros / multa (R$)". O botão **"Calcular encargos"** sugere 2% de multa mais 1% de juros ao mês, contado por dia de atraso. Você pode trocar.
5. "Desconto (R$)".
6. **"Confirmar pagamento"** ou **"Confirmar recebimento"**.

O que o sistema grava: a baixa no histórico do título e o movimento no extrato da conta, na data informada.

O que ele recusa:

- Título que espera aprovação ou que foi recusado.
- Data em mês fechado.
- Título já quitado ou cancelado.

Se a conta ficar negativa, o sistema avisa, mas deixa continuar.

### Pagar vários títulos de uma vez

1. Marque os títulos na lista.
2. Clique em **"Liquidar em lote"** (até 200 por vez).
3. Escolha a conta e a data e confirme.

No lote não há campo de juros, desconto nem valor parcial. Se um dos títulos precisa disso, pague separado.

### Estornar um pagamento ou recebimento

Onde: ação **"Estornar pagamento"**. Se o título tem pagamento parcial, aparece "Estornar o último pagamento parcial".

1. Escreva o motivo (mínimo de 5 letras).
2. Decida a data. Sem marcar nada, o dinheiro volta **hoje**. Marque **"Foi erro de lançamento: desfazer na data original"** quando o pagamento nunca existiu. Essa opção só funciona se o mês original estiver aberto.
3. Confirme.

O título volta para em aberto. Os pagamentos parciais são desfeitos um de cada vez, do último para o primeiro.

Casos especiais:

- Se o pagamento veio da conciliação, a linha do extrato volta para pendente.
- Se uma linha do banco pagou vários títulos juntos, desfaça na **Conciliação Bancária**, não aqui.
- Se o título foi quitado com adiantamento, estorne a compensação em **Adiantamentos**.

### Prorrogar um vencimento

Onde: ação **"Prorrogar vencimento"**, só em título em aberto.

1. "Novo vencimento". Precisa ser depois do atual.
2. "Juros/acréscimo (R$, opcional)". É somado ao valor do título.
3. "Motivo" (mínimo de 10 letras).

A mudança fica registrada no "Dossiê". Título que veio de outro módulo não aceita juros: prorrogue sem acréscimo.

### Cancelar ou excluir um título

- **"Cancelar com motivo"**: pede motivo de pelo menos 10 letras. O registro fica guardado como cancelado. É o caminho recomendado.
- **"Excluir"**: apaga o título.

As duas só aparecem para título em aberto, sem nenhuma baixa e lançado à mão.

Título que nasceu em outro módulo não pode ser cancelado nem excluído aqui. Use **"Abrir origem"** e cancele ou altere lá. São eles:

- **A pagar:** financiamento, nota de entrada, compra de animais, abastecimento, ordem de serviço, frete, comissão ou frete de nota de saída, comissão de romaneio, manejo sanitário, reforma de pasto, entrada de estoque sem nota e ajuste de hedge.
- **A receber:** romaneio, nota de saída, frete, venda de máquina, indenização de animal e ajuste de hedge.

Nesses títulos, valor, parceiro e lote ficam travados. O vencimento e o centro de custo podem mudar.

### Cadastrar uma conta que se repete

Onde: botão **"Recorrentes"** e depois **"Nova recorrência"**. Serve para aluguel, energia, salário, arrendamento.

1. Informe descrição, valor, fazenda, fornecedor ou cliente e categoria.
2. "Primeiro vencimento". Pode ser até 31 dias atrás.
3. "Repetir a cada" e a unidade: dias, semanas ou meses.
4. "Até quando (opcional)".
5. "Reajuste (%)" e "Aplicar reajuste a cada (meses)", opcionais. O reajuste vai de -50% a 100%.

O sistema mantém os títulos gerados para os próximos 3 meses. Isso acontece todo dia e também ao abrir a tela. A descrição ganha o mês, por exemplo "(01/2027)".

- **Editar** muda só os próximos. O que já foi gerado continua igual.
- **"Encerrar"** para de gerar. Não apaga os que já existem.
- Se o mês do vencimento está fechado, o título entra com data de hoje e o vencimento original.
- Empresa com a assinatura suspensa, cancelada ou em modo de consulta não gera novos títulos.

### Ratear um gasto entre lotes

Onde: ação **"Ratear entre lotes"** no título.

1. Escolha "Dividir por": percentual digitado, cabeça-dia (com período "De" e "Até"), peso vivo atual, número de cabeças ou área do pasto do lote.
2. Clique em **"Sugerir divisão"** ou **"Dividir igualmente"** e ajuste.
3. A soma precisa dar 100%.
4. **"Salvar rateio"**. Para desfazer, **"Remover rateio"**.

Não rateie ração, compra de gado, combustível nem frete. Esses gastos já viram custo do lote por outro caminho. Ratear contaria duas vezes.

### Ver contas por idade, anexos e histórico

- **"Por idade"** (a pagar) e **"Inadimplência"** (a receber): totais por parceiro, a vencer e vencidos de 1 a 30, 31 a 60, 61 a 90 e mais de 90 dias. Tem "Exportar".
- **"Calendário"** (a pagar) e **"Previsão"** (a receber): vencimentos por data.
- **"Anexos"**: guarda PDF, JPG, PNG, WEBP ou XML de até 10 MB.
- **"Dossiê"**: conta a história do título. Mostra origem, vencimento, baixas, estornos, prorrogações, juros e descontos.

### Cadastrar contas bancárias e caixa

Onde: **Contas Bancárias > "Nova conta"**.

1. Escolha o tipo: Corrente, Custeio, Poupança, Invest. ou Dinheiro.
2. Para banco: "Banco / Instituição", "Código do Banco" (3 dígitos), "Agência", "Número da Conta" e "Apelido".
3. Para **Dinheiro**: só o nome do caixa e o saldo.
4. "Vinculação (CNPJ / Empresa)", ou uso global.
5. "Saldo inicial (R$)" e "Saldo valendo desde (opcional)".

Regras:

- Mudar o saldo de uma conta existente cria um **ajuste** no extrato. Exige motivo e permissão de estorno.
- Limite de crédito não existe em conta Dinheiro nem Custeio.
- "Rende quantos % do CDI" só aparece em investimento.
- Conta com movimento não pode ser excluída. Use **"Desativar conta"**. O caminho de volta é "Reativar conta".
- **"Extrato"** mostra os 100 últimos movimentos. Para um período inteiro, use o relatório "Extrato por Conta (fechamento)".

### Transferir entre contas

Onde: **Contas Bancárias > "Transferir"**.

1. "De (sai)", "Para (entra)", "Valor (R$)" e "Data". Todos obrigatórios. A data não pode ser futura.
2. Observação, se quiser.
3. Confirme.

O sistema grava a saída numa conta e a entrada na outra, juntas. Transferência não é receita nem despesa: não entra no resultado.

Para desfazer: em "Últimas transferências" (as 8 mais recentes), clique em Estornar e escreva o motivo (mínimo de 5 letras). O estorno pode ser hoje ou na data original.

### Conferir o extrato do banco (conciliação)

Onde: **Conciliação Bancária**.

1. Clique em **"Importar extrato (OFX/CSV)"**, até 5 MB. Importar o mesmo arquivo de novo não duplica.
2. Trabalhe na aba "Pendentes". As outras são "Conciliadas" e "Ignoradas".
3. Para cada linha, escolha o que fazer:
   - **"Já lançado no sistema"**: o pagamento já foi registrado, com o mesmo valor, até 3 dias de diferença. Só liga os dois. O saldo não muda. Olhe esta opção primeiro.
   - **Sugestão com "% PARECIDO"**: um título em aberto que combina. Clique em Confirmar para baixar o título.
   - **"Escolher o título"**: você aponta qual é.
   - **"Lançar direto"**: cria a conta e já concilia. Boa para tarifa de banco.
   - **"Ignorar"**: tira da lista, com motivo (mínimo de 3 letras).
4. Se o valor do banco não bate com o título, o sistema pergunta:
   - Banco **maior**: "Juros ou multa: quita o título".
   - Banco **menor**: pagamento parcial, ou "Desconto: quita o título".
5. Uma linha pode pagar vários títulos. Marque a opção e escolha os títulos. A soma precisa ser exata.

Saída do banco só combina com conta a pagar. Entrada só combina com conta a receber.

**"Desfazer"** volta atrás. A baixa é estornada na data original, se o mês está aberto. Se está fechado, entra hoje. Um título criado por "Lançar direto" é apagado.

A tela também compara o saldo do arquivo com o do sistema e mostra o quadro **"No sistema e não no banco"**, com até 12 lançamentos que o banco ainda não confirmou.

### Contratar e acompanhar um financiamento

Onde: **Contas Bancárias > "Crédito rural" > "Novo financiamento"**.

1. Descrição, tipo (Custeio, Investimento, CPR ou Outro) e instituição.
2. Valor financiado e taxa ao ano (0 a 200%).
3. Sistema: SAC, Price ou Parcela única.
4. Número de parcelas (1 a 240) e periodicidade: mensal, trimestral, semestral ou anual.
5. Carência de 0 a 120 meses. Escolha se os juros da carência são somados ao saldo ou pagos em parcelas só de juros.
6. Data da contratação e primeiro vencimento.
7. Fazenda e, se quiser, "Conta onde o crédito foi liberado". Se informar, o dinheiro entra no extrato.
8. Número da cédula, linha, finalidade e garantias.
9. **"Contratar e gerar parcelas"**.

O sistema grava o contrato e cria todas as parcelas em Contas a Pagar, com principal e juros separados. Pague cada uma por lá.

Depois de contratar, só os dados descritivos podem ser editados. Se errou valor, taxa ou prazo, cancele e contrate de novo.

**Liquidar antes do prazo**

1. **"Liquidar antes do prazo"**: informe data, valor negociado e conta.
2. O sistema separa o que é principal e o que é juro.
3. Se houver regra de aprovação para o valor, a liquidação vira um título em Contas a Pagar. Ela só se completa quando for aprovada e paga. Até lá, dá para usar **"Desistir da liquidação"** (motivo de 5 letras).
4. Se uma parcela tem pagamento parcial, o sistema recusa. Quite ou estorne essa parcela antes.

Estornar a baixa da liquidação reabre o contrato.

**Cancelar o contrato**: só se nenhuma parcela foi paga. Pede motivo e estorna a liberação do crédito.

### Registrar e usar adiantamentos

Onde: **Adiantamentos**. As abas separam os "DE CLIENTES (recebidos)" dos "A FORNECEDORES (pagos)".

1. **"Novo adiantamento"**: parceiro, valor, conta e data.
2. Se for a fornecedor e o valor cair na regra de aprovação, nenhum dinheiro sai ainda. Vira um pedido: "Aguardando aprovação", depois "Aprovado: falta pagar" ou "Recusado". O dinheiro só sai quando alguém clica em **"Pagar"**. "Desistir do pedido" encerra.
3. Adiantamento de cliente não pede aprovação.

Para usar o adiantamento:

1. **"Compensar contra um título"**: escolha um título do mesmo parceiro.
2. Informe a "Data do acerto" (não pode ser futura) e o valor, até o saldo do adiantamento.
3. Se cobrir tudo, o título fica quitado. Se não, fica parcial.

Compensar **não mexe no caixa**, porque o dinheiro já tinha entrado ou saído antes.

Para desfazer: "Ver compensações" e **"Estornar compensação"**. Para cancelar o adiantamento, ele não pode ter compensação. Adiantamento de barter não se cancela por aqui.

A tela alerta quando um adiantamento está há muito tempo sem uso. O número de dias fica na Configuração fiscal. **"EXPORTAR POSIÇÃO (CSV)"** mostra o saldo dos adiantamentos numa data.

### Ler o Fluxo de Caixa

1. A tela abre mostrando de 30 dias atrás até 90 dias à frente.
2. As abas separam: "Livro Caixa", "Entradas", "Saídas", "Ambos", "A Realizar" e "Realizado".
3. **"Vendas previstas dos lotes"** soma uma estimativa das vendas de gado. São marcadas como "Estimado". Não são títulos.
4. **"Parcelas dos contratos"** mostra o previsto dos contratos.
5. O quadro **"Previsto por semana"** (ou por mês) resume o que vem pela frente.
6. **"Nova receita"** e **"Nova despesa"** abrem o mesmo formulário das contas.

Um lançamento já realizado não se edita por aqui. Estorne a baixa em Contas a Pagar ou a Receber.

### Ler o Resultado (DRE)

1. Escolha o "Período": este mês, este trimestre, este ano, safra (julho a junho) ou datas livres, até 800 dias.
2. Escolha a "Forma de apurar":
   - **Competência**: conta no mês em que a venda ou o gasto aconteceu, mesmo sem ter sido pago.
   - **Caixa**: conta no dia em que o dinheiro entrou ou saiu.
3. Filtre por centro de custo, se quiser.
4. "Exportar" baixa em CSV.

Preste atenção aos avisos da tela. Eles dizem quando há lançamento sem categoria (botão "Classificar") e quando há venda de animal **sem custo**, o que faz o lucro parecer maior do que é.

**"Ver conciliação com a margem dos lotes vendidos"** compara o DRE com as vendas. "Resultado por centro de custo" abre por destino.

### Preparar o LCDPR

O LCDPR é uma obrigação do produtor rural pessoa física. **As escolhas fiscais desta tela dependem do seu contador.**

1. Peça ao contador para revisar **Administração > Configuração fiscal**, em especial "LCDPR: decisões do contador".
2. Abra **LCDPR** e escolha o "Ano Base" (o atual ou um dos dois anteriores).
3. **"Conferir com o Financeiro"**: mostra as diferenças, sem gravar.
4. **"Importar Financeiro"**: traz só o que ainda não está no livro. **"Sincronizar"** atualiza o que mudou.
5. Revise em "Lançamentos (Q100)" e "Resumo Mensal (Q200)". Para algo fora do Financeiro, use **"Novo Lançamento"**.
6. Em "Terceiros (0045)", informe os participantes do imóvel. A soma precisa dar 100%.
7. Em "Gerar Arquivo (pré-visualização)", corrija os erros apontados e baixe.

O arquivo é uma **pré-visualização**. Ele precisa ser aberto no validador da Receita Federal e assinado lá, com certificado digital. Se ainda houver erro, o nome do arquivo termina em "\_INCOMPLETO".

Depois de entregar, use **"Marcar como entregue"**. Se algum pagamento daquele ano mudar depois, a tela avisa que o livro ficou diferente. Após corrigir, "Selar novamente".

### Mandar os números para o contador

Há três caminhos:

- **Fluxo de Caixa > "Exportar para o contador"**: livro caixa em Excel, por período e conta, até 800 dias. Traz data, conta, valor, histórico, categoria, natureza do LCDPR, parceiro, documento, centro de custo e lote.
- **Administração > Contabilidade > "Baixar CSV"**: lançamentos por Competência (data do documento) ou por Caixa (cada pagamento na data em que ocorreu). Cancelados não entram.
- **Relatórios > Financeiro & DRE**: DRE, razão por categoria, extrato por conta. Veja o manual de Início e Relatórios.

### Fechar o mês

Onde: **Administração > Configurações > Financeiro > "Períodos Contábeis"**.

1. Clique em **"Fechar"** no mês desejado.
2. O sistema mostra pendências: contas em aberto, extrato não conciliado, notas sem título. Elas são um aviso. Não impedem fechar.
3. Se quiser que o mês feche sozinho, preencha a data em "Bloqueio Automático".

O fechamento por esta tela vale para a **empresa inteira**, não por fazenda.

O que fica travado no mês fechado:

- incluir, excluir ou cancelar título com data de documento naquele mês;
- mudar valor, data, categoria, fazenda, centro de custo ou parceiro desses títulos;
- registrar pagamento, transferência ou ajuste com data naquele mês;
- movimentar estoque, notas e compensações daquele mês.

O que continua livre:

- pagar hoje um título de mês fechado (o dinheiro sai hoje);
- mudar o vencimento.

Para reabrir: **"Reabrir"**, com motivo de pelo menos 10 letras. Fica gravado na auditoria. O fechamento do rebanho é outro, em Configurações > Rebanho.

### Exigir aprovação para valores altos

Onde: **Aprovações > regras** (só para quem configura). Crie uma regra para "Contas a Pagar" com faixa de valor, etapas, aprovador e prazo.

Como funciona no Financeiro:

- O título dentro da faixa entra na fila assim que é lançado. O aprovador recebe aviso no sino.
- Parcelas da mesma compra são somadas. Dividir em parcelas não escapa da regra.
- Enquanto não for aprovado, o título não pode ser pago de jeito nenhum: nem inteiro, nem parcial, nem em lote, nem por adiantamento, nem pela conciliação.
- Se depois de aprovado alguém **aumentar o valor**, trocar o fornecedor ou trocar um boleto já informado, a aprovação recomeça.
- Quem lançou ou alterou não pode aprovar, a menos que a regra permita.
- Recusar e reverter pedem motivo.
- Títulos lançados antes de a regra existir não são puxados para a fila.

## Regras de cálculo

**Encargos por atraso (sugestão)**

Multa de 2% mais juros de 1% ao mês, por dia de atraso (mês de 30 dias).
Exemplo: R$ 1.000 com 30 dias de atraso = 20 de multa + 10 de juros = **R$ 30**. R$ 10.000 com 15 dias = 200 + 50 = **R$ 250**.

**Pagamento e saldo do título**

- Dinheiro que sai da conta = principal pago + juros.
- Falta pagar = saldo - principal pago - desconto.

Exemplo: título de R$ 10.000, pagamento de R$ 4.000. Faltam **R$ 6.000**.

**Parcelas**

O valor é dividido por igual. A diferença de centavos vai para a última. Exemplo: R$ 100 em 3 vezes = 33,33 + 33,33 + 33,34.

**Reajuste de conta que se repete**

Valor = valor inicial × (1 + reajuste) elevado ao número de períodos completos.
Exemplo: R$ 1.000 com 10% a cada 12 meses. No 13º mês, R$ 1.100. No 25º, R$ 1.210.

**Juros do financiamento**

A taxa ao ano vira taxa do período por juros compostos: (1 + taxa ao ano) elevado a (meses ÷ 12).
Exemplo: R$ 100.000 a 12% ao ano, parcela única em 12 meses = **R$ 112.000**, sendo R$ 12.000 de juros. Tarifa, seguro e IOF não entram na conta.

**Liquidação antecipada**

Principal pago = o menor entre o valor negociado e o principal em aberto. O que passar disso é juro.

**Semelhança na conciliação**

A nota soma: valor igual (60) ou com até 2% de diferença (30); vencimento até 2 dias (25), 7 dias (15) ou 30 dias (5); nome parecido (15). O sistema sugere a partir de 60.

**Fluxo de caixa**

- Realizado: vem do extrato das contas. Transferência e saldo inicial ficam de fora.
- Previsto: títulos em aberto até a data final. O que já venceu pesa hoje.
- Saldo projetado: começa no saldo real das contas. No mesmo dia, as saídas entram antes das entradas.
- "Fôlego de caixa" = (saldo - contas vencidas e dos próximos 30 dias) ÷ total pago no mês.

Exemplo: saldo de R$ 100.000, R$ 40.000 a pagar em 30 dias, R$ 30.000 pagos no mês. Fôlego = 60.000 ÷ 30.000 = **2 meses**.

**Painel do Financeiro**

- "Quanto tempo o caixa aguenta" = saldo ÷ média paga por mês nos últimos 90 dias.
- "Folga para pagar as contas" = (saldo + a receber) ÷ a pagar.
- "Saúde financeira" = folga × 30, até no máximo 100. De 70 para cima, aparece "SAUDÁVEL".

"Quanto tempo o caixa aguenta" e "Fôlego de caixa" são contas diferentes. É normal os números não baterem.

**DRE por competência**

| Linha                        | De onde vem                                                                                   |
| ---------------------------- | --------------------------------------------------------------------------------------------- |
| Receita bruta                | venda de gado na data do acerto; nota de saída e outros títulos pela data do documento        |
| (-) Deduções                 | Funrural, descontos do frigorífico e retenções                                                |
| (-) Custo do que foi vendido | valor de compra dos animais vendidos e custo médio dos produtos vendidos                      |
| (-) Insumos consumidos       | ração, remédio e outros, quando saem do estoque                                               |
| (-) Despesas                 | contas a pagar pela data do documento, sem gado e sem a parte que foi para o estoque          |
| (-) Perdas                   | animais mortos (valor de compra), faltas de inventário, vencidos, ajustes, perdas em trânsito |
| (-) Despesas financeiras     | juros pagos, descontos dados, juros de financiamento                                          |
| (+) Receitas financeiras     | juros recebidos e descontos obtidos                                                           |
| = Resultado do período       | a soma de tudo                                                                                |

Pontos que confundem:

- **Comprar gado ou insumo não é despesa na hora.** Vira custo quando o animal é vendido ou o insumo é usado. A compra aparece só como informação.
- **O custo do animal vendido aqui é só o valor de compra.** Ração, remédio e mão de obra aparecem nas linhas deles, no mês em que foram gastos. Por isso a margem do DRE não é igual à margem do lote.
- **O juro do financiamento** entra no mês do vencimento da parcela.
- **Devolução a fornecedor** reduz a compra no mês da devolução.
- **Devolução de venda** aparece em "Devoluções de venda" e reduz a receita no mês da devolução. O custo do que voltou ao estoque também sai.

Fora do resultado, a tela mostra ainda a depreciação das máquinas e a variação do valor do rebanho.

**Variação do valor do rebanho**

Valor de cada animal = peso × rendimento ÷ 15 × preço da arroba.
Exemplo com rendimento de 52%: um boi que foi de 450 kg (arroba a R$ 300) para 480 kg (arroba a R$ 330).
480 × 0,52 ÷ 15 × 330 = 5.491,20. 450 × 0,52 ÷ 15 × 300 = 4.680,00. Variação = **R$ 811,20**.
Vaca usa preço 12% menor. Bezerro é avaliado por cabeça. É um valor estimado, não dinheiro em caixa.

**DRE por caixa**

Entradas - saídas - parcelas de financiamento ± outros movimentos = variação do caixa. "Outros movimentos" são transferências, adiantamentos, saldo inicial, ajustes e liberação de crédito.

**LCDPR**

Uma linha para cada pagamento ou recebimento em dinheiro, na data em que ocorreu. Compensação de adiantamento não entra, porque o dinheiro já foi contado antes. Caixa em dinheiro usa a conta 000. Pagamento sem conta usa a 999. Categoria sem natureza definida entra como 01 (receita) ou 29 (despesa), com aviso.

## O que este módulo envia e recebe de outros

| Ação                               | Módulo que muda          | O que muda                                            | Como desfazer                                        |
| ---------------------------------- | ------------------------ | ----------------------------------------------------- | ---------------------------------------------------- |
| Compra de gado confirmada          | Financeiro               | cria as parcelas a pagar                              | cancelar ou estornar na compra                       |
| Nota de entrada lançada            | Financeiro               | cria a conta a pagar                                  | estornar a nota                                      |
| Entrada de estoque sem nota        | Financeiro               | pode criar a conta a pagar                            | estornar a entrada no Estoque                        |
| Abastecimento, serviço ou frete    | Financeiro               | cria a conta a pagar (ou a receber, no frete vendido) | estornar na Frota                                    |
| Manejo sanitário com serviço       | Financeiro               | cria a conta do prestador                             | corrigir na Sanidade                                 |
| Reforma de pasto                   | Financeiro               | cria a conta a pagar                                  | corrigir em Pastagem                                 |
| Romaneio de venda ou nota de saída | Financeiro               | cria a conta a receber e a comissão                   | estornar o recebimento e depois o romaneio ou a nota |
| Venda de máquina                   | Financeiro               | cria a conta a receber                                | desfazer na Frota                                    |
| Indenização por morte de animal    | Financeiro               | cria a conta a receber                                | desfazer a baixa do animal                           |
| Ajuste de hedge                    | Financeiro               | cria título a pagar ou a receber                      | desfazer no Mercado                                  |
| Título ligado ou rateado a lote    | Rebanho                  | aumenta o custo do lote                               | "Remover rateio" ou tirar o lote do título           |
| Consumo de estoque                 | Financeiro (DRE)         | vira custo no mês da saída                            | estornar a saída no Estoque                          |
| Venda e morte de animal            | Financeiro (DRE)         | custo do vendido e perda                              | estornar a venda ou a baixa                          |
| Título na faixa da regra           | Aprovações               | entra na fila e trava o pagamento                     | aprovar, recusar ou cancelar o título                |
| Fechar o mês                       | Estoque, Compras, Vendas | bloqueia lançamentos naquele mês                      | "Reabrir" com motivo                                 |
| Pagar, receber ou vencer título    | Início e Relatórios      | muda saldo, resultado e avisos                        | estornar a baixa                                     |

Regra geral: um título que veio de outro módulo se corrige **no módulo de origem**. Se ele já foi pago ou recebido, estorne a baixa primeiro.

## O que foi testado

Os testes automáticos conferem o cálculo e a tela, sem banco. Os cenários de banco executam a operação inteira no banco e desfazem no fim. O registro do projeto diz que os cenários da última rodada passaram em 24/12/2026. Os arquivos ficam em `src/` e `supabase/tests/`.

| Assunto                                          | Como foi conferido                  | Onde está a prova                                                                                                                 | Situação                         |
| ------------------------------------------------ | ----------------------------------- | --------------------------------------------------------------------------------------------------------------------------------- | -------------------------------- |
| Validação do lançamento e "já foi pago"          | teste automático                    | `src/pages/Finance/titulos.test.ts`                                                                                               | testado                          |
| Condição 0/30/60 e centavos na última            | teste automático                    | `src/pages/Finance/titulosCondicao.test.ts`                                                                                       | testado                          |
| Lista, abas, busca, filtros, só leitura          | teste automático                    | `src/pages/Finance/AccountsPayable/__tests__/AccountsPayable.test.tsx`                                                            | testado (contas a pagar)         |
| Despesa, pagamento parcial e recebimento         | uso pelas telas na conta de teste   | `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md`                                                                               | testado                          |
| Baixa total e parcial, juros, desconto           | teste automático e cenário de banco | `src/utils/baixaTitulo.test.ts`, `cenario_baixa_parcial_fin04_fin05.sql`, `cenario_pct08_resumo_mes_baixa_parcial.sql`            | testado                          |
| Multa e juros sugeridos                          | teste automático                    | `src/utils/encargosFinanceiros.test.ts`                                                                                           | testado                          |
| Estorno e estorno na data original               | cenário de banco                    | `cenario_baixa_parcial_fin04_fin05.sql`, `cenario_pct35_estorno_data_original.sql`                                                | testado; não testado pelas telas |
| Título de outro módulo não some pelo Financeiro  | teste automático e cenário de banco | `src/lib/lote8Origens.test.ts`, `cenario_lote8_financeiro.sql`, `cenario_pct17_estornos.sql`                                      | testado                          |
| Boleto, regra de repetição e prorrogação         | teste automático                    | `src/pages/Finance/recorrencia.test.ts`                                                                                           | testado; não testado pelas telas |
| Conta que se repete em mês fechado               | cenário de banco                    | `cenario_lote8_financeiro.sql`                                                                                                    | testado                          |
| Rateio entre lotes                               | cenário de banco                    | `cenario_pct35b_rateio.sql`                                                                                                       | testado; não testado pelas telas |
| Transferência entre contas                       | cenário de banco e uso pelas telas  | `cenario_financeiro_urgente_pct08.sql`, `cenario_lote1_transferencia_e_alcada.sql`, plano de 23/12                                | testado                          |
| Saldo inicial da conta                           | cenário de banco                    | `cenario_pct35b_saldo_inicial.sql`                                                                                                | testado                          |
| Leitura do extrato OFX/CSV e sugestões           | teste automático                    | `src/pages/Finance/extratoParser.test.ts`                                                                                         | testado                          |
| Conciliar, parcial e desfazer                    | cenário de banco                    | `cenario_lote8_financeiro.sql`, `cenario_lote14_venda_e_financeiro.sql`                                                           | testado; não testado pelas telas |
| Crédito rural e liquidação antecipada            | cenário de banco                    | `cenario_pct27_credito_rural.sql`, `cenario_pct27_estorno_liquidacao.sql`, `cenario_lote8_financeiro.sql`                         | testado; não testado pelas telas |
| Adiantamento, compensação e aprovação            | teste automático e cenário de banco | `src/pages/Finance/posicaoAdiantamentos.test.ts`, `cenario_lote8_adiantamento_alcada.sql`, `cenario_financeiro_urgente_pct08.sql` | testado; não testado pelas telas |
| Fluxo de caixa e saldo projetado                 | teste automático, cenário e telas   | `src/utils/fluxoCaixaProjecao.test.ts`, `cenario_pct38_fluxo_caixa.sql`, `cenario_lote11_caixa_e_painel.sql`                      | testado                          |
| Indicadores do Painel do Financeiro              | cenário de banco                    | `cenario_pct35b_indicadores.sql`                                                                                                  | testado (somas de títulos)       |
| DRE por competência e caixa                      | teste automático, cenário e telas   | `src/utils/dre.test.ts`, `cenario_pct16_competencia.sql`, `cenario_pct35_dre_economico.sql`                                       | testado                          |
| Variação do valor do rebanho                     | cenário de banco                    | `cenario_lote14_ano_da_fazenda.sql`                                                                                               | testado                          |
| Centro de custo no resultado                     | cenário de banco                    | `cenario_pct35b_centros_custo.sql`                                                                                                | testado                          |
| Montagem do arquivo LCDPR                        | teste automático                    | arquivos `.test.ts` em `src/pages/Finance/LCDPR/utils/` e `LCDPRTerceiros.test.tsx`                                               | testado só o cálculo             |
| Arquivo LCDPR no validador da Receita            | nunca testado                       | sem prova                                                                                                                         | não testado                      |
| Mês fechado                                      | teste automático e cenário de banco | `src/utils/periodoContabil.test.ts`, `cenario_lote8_mes_fechado.sql`, `cenario_periodo_contabil_reabertura.sql`                   | testado; não testado pelas telas |
| Aprovação trava pagamento, parcelas somam        | teste automático e cenário de banco | `src/utils/alcadaAcesso.test.ts`, `cenario_pct04_fin07_alcada.sql`, `cenario_lote1_transferencia_e_alcada.sql`                    | testado; não testado pelas telas |
| Anexos, "Por idade" e "Calendário" na tela       | nunca testado                       | sem prova encontrada                                                                                                              | não testado                      |
| "Exportar para o contador" e Contabilidade (CSV) | nunca testado                       | sem prova encontrada                                                                                                              | não testado                      |
| Escolhas da Configuração fiscal na tela          | nunca testado                       | sem prova encontrada (o efeito no LCDPR tem teste automático)                                                                     | não testado                      |

## Limites e pendências

**Dependem do contador**

- **LCDPR por declarante.** O livro é um só por empresa. Se há mais de um produtor (CPF) na mesma conta, a separação ainda não foi definida.
- **Caixa em dinheiro como conta 000.** Precisa ser confirmado com o contador.
- **Financiamento no LCDPR.** O padrão lança só o juro e está marcado na tela como provisório.
- **Barter (troca), adiantamento e Funrural no LCDPR.** Há opções na Configuração fiscal, mas a escolha é do contador. O padrão do Funrural é lançar a venda pelo valor bruto e a retenção como despesa.
- **Naturezas das categorias.** Categoria sem natureza entra num código padrão. Revise antes de gerar o arquivo.

**Decisões em aberto**

- Os juros de uma prorrogação são somados ao valor do título. Eles não aparecem em despesas financeiras no DRE.
- Conta bancária ligada só à empresa aparece para usuários de todas as fazendas.

**O que o módulo não faz**

- Não paga boleto nem PIX. Só registra o que foi pago fora do sistema.
- Não busca o extrato no banco sozinho. É preciso baixar o arquivo e importar.
- Não envia o LCDPR à Receita.
- Não fecha o mês por fazenda pela tela.
- Financiamento não inclui tarifa, seguro nem IOF.
- A aba "Plano de Contas" em Configurações aparece como "Em Breve".

**Pontos para conferir com cuidado**

## Dúvidas comuns

**Paguei a conta errada. O que faço?**
Use "Estornar pagamento", marque "Foi erro de lançamento: desfazer na data original" e pague a certa. Se o mês já fechou, o estorno entra com data de hoje.

**Por que não consigo excluir um título?**
Ou ele já teve pagamento (estorne antes), ou veio de outro módulo. Neste caso, clique em "Abrir origem" e cancele por lá.

**O sistema diz que o mês está fechado. E agora?**
Lance com data de um mês aberto ou peça para alguém com acesso reabrir o período. Pagar hoje uma conta antiga é permitido.

**O título diz que aguarda aprovação. Como pago?**
Só depois da decisão em "Aprovações". Quem lançou o título não pode aprovar, a menos que a regra permita.

**Comprei 100 bois e o DRE não mostrou a despesa. Está errado?**
Não. O gado comprado é estoque vivo. O custo aparece quando ele é vendido ou morre. Para ver o dinheiro que saiu, mude para "Caixa".

**Por que o DRE e o Fluxo de Caixa dão números diferentes?**
O DRE por competência conta quando aconteceu. O fluxo conta quando o dinheiro mudou de mão.

**Meu lucro na venda de gado parece alto demais. Por quê?**
Veja se a tela avisa que há animal vendido sem custo. Isso acontece quando o animal foi cadastrado sem valor de compra.

**Transferi dinheiro entre minhas contas e não apareceu no resultado. É normal?**
É. Transferência não é ganho nem gasto.

**Compensei um adiantamento e o saldo do banco não mudou.**
Está certo. O dinheiro entrou ou saiu quando o adiantamento foi feito.

**Importei o extrato duas vezes. Vai duplicar?**
Não. Linhas já importadas são reconhecidas.

**Onde fica o Crédito Rural?**
Em Contas Bancárias, no botão "Crédito rural".

**Posso entregar o arquivo do LCDPR direto?**
Não. Passe pelo validador da Receita, revise com o contador e assine lá.
