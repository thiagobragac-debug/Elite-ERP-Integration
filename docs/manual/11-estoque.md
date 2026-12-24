# Estoque

## O que faz

O Estoque mostra o que a fazenda tem guardado, onde está, quanto custou e quando vence. Toda entrada e toda saída vira uma linha no histórico, e essa linha nunca é apagada: para corrigir, o sistema lança o contrário (estorno). O custo de cada produto é a média do que foi pago, calculada por depósito. Os outros módulos usam esse mesmo estoque: a vacina aplicada, o trato do cocho, o diesel do tanque e a peça da oficina saem daqui.

Telas do menu **Estoque**:

- **"Painel"** (`/estoque/dashboard`): valor guardado, itens em falta, vencimentos, últimas movimentações.
- **"Insumos e Serviços"** (`/estoque/insumo`): cadastro dos itens, com saldo, custo e pedido de compra.
- **"Depósitos"** (`/estoque/deposito`): cadastro dos locais, ocupação, lotes e temperatura.
- **"Movimentações"** (`/estoque/movimentacao`): entradas, saídas, perdas, transferências e relatórios de consumo.
- **"Lotes e validades"** (`/estoque/lotes`): o que vence e quando.
- **"Requisições de materiais"** (`/estoque/requisicoes`): quem está no campo pede, o almoxarife entrega.
- **"Recebimento de compras"** (`/estoque/recebimento`): contagem da carga antes de a nota ser lançada.
- **"Ficha do item"** (`/estoque/ficha`): histórico de um item em um depósito, com saldo linha a linha.
- **"Posição em data"** (`/estoque/posicao`): quanto havia em estoque no fim de um dia.
- **"Rastreabilidade de lote"** (`/estoque/rastreabilidade`): em quais animais um lote de produto foi usado.
- **"Inventário"** (`/estoque/inventario`): contagem física e acerto do saldo.

Fora do menu:

- **"Saldo inicial do estoque"** (`/estoque/saldo-inicial`): lança de uma vez o que já existia. Abre pelo quadro "Primeiros passos", passo "Lance o estoque inicial", botão "Lançar saldo".
- **"Parâmetros do Estoque"**: fica na configuração de módulos da Administração, parte de Estoque.

Quem tem acesso, nos perfis que o sistema cria (o administrador pode mudar):

| Perfil padrão       | Ver | Lançar | Aprovar | Excluir e estornar |
| ------------------- | --- | ------ | ------- | ------------------ |
| Administrador geral | sim | sim    | sim     | sim                |
| Proprietário        | sim | sim    | sim     | sim                |
| Gerente da Fazenda  | sim | sim    | sim     | não                |
| Capataz / Vaqueiro  | sim | sim    | não     | não                |
| Veterinário         | sim | não    | não     | não                |
| Comprador           | sim | não    | não     | não                |
| Contador            | sim | não    | não     | não                |
| Financeiro          | não | não    | não     | não                |

Existe também a permissão "Estoque: só requisitar materiais", para quem no campo só pode pedir.

Plano: o menu aparece quando o plano inclui o Estoque. O plano também limita a quantidade de depósitos e de produtos ativos. Serviço não conta nesse limite.

## Antes de começar

1. **Fazenda** escolhida no topo. Com "Todas as fazendas" dá para consultar, mas não para lançar.
2. **Depósito** cadastrado na fazenda.
3. **Insumos** cadastrados, com a unidade certa. Depois da primeira movimentação a unidade não muda mais.
4. **Fornecedor** cadastrado em Compras, se a entrada for gerar conta a pagar.
5. **Máquinas, pastos e lotes de animais** cadastrados, para dizer onde o insumo foi gasto.
6. **"Parâmetros do Estoque"** revisados pelo administrador (ver no fim de "Como usar").

Ordem recomendada na primeira semana: depósitos, saldo inicial, e só então os lançamentos do dia.

## Como usar

### Ler o Painel

Onde: **Estoque > "Painel"**.

1. No alto, escolha "Todos os Armazéns" ou um depósito.
2. Veja a faixa de avisos. Cada aviso é um atalho: itens com lote vencido, abaixo do mínimo, vencendo nos próximos dias, inventários aguardando aprovação, transferências em trânsito e requisições abertas.
3. Confira os quatro cartões: "Patrimônio em Insumos", "Ruptura de Estoque", "Vencimentos Próximos" e "Giro de Estoque".
4. Em "Itens para Reposição Urgente" aparecem 4 itens. O botão "Solicitar compra" cria **uma solicitação só**, com todos os itens críticos da fazenda, e abre Compras.
5. "Fluxo de Movimentação" traz as 6 últimas movimentações. "Ver log de movimentos" abre a lista completa.
6. "Curva ABC (Top 5 - Classe A)" mostra onde está o dinheiro parado. "Cobertura de Estoque" mostra para quantos dias o saldo dá.

O botão "Valoração total" recalcula e mostra o valor de todo o estoque.

### Cadastrar um insumo ou serviço

Onde: **Estoque > "Insumos e Serviços" > "Novo item"**.

1. "Nome do Item" (obrigatório).
2. "Tipo do Item": Insumo / Produto ou Serviço.
3. "Categoria". Pode escolher ou digitar uma nova.
4. "Unidade". Escolha a medida que você **usa**, não a do pacote: ml para vacina, kg para ração. O pacote vai em "Embalagens de compra".
5. Se já existe saldo, preencha "Estoque inicial", "Depósito do estoque inicial" e "Custo Padrão (R$)". Se o item controla lote, informe também "Lote do estoque inicial" e "Validade do lote".
6. "Estoque mínimo": abaixo dele o item entra na lista de reposição.
7. Abra os blocos recolhidos só se precisar.
8. Clique em "Salvar Item".

Blocos recolhidos:

- **"Farmácia e carência"**: carência de abate e de leite, princípio ativo, via, dose padrão, registro, exigência de veterinário e de receituário, faixa de sexo e idade. É daqui que a Sanidade tira a carência e os bloqueios.
- **"Nutrição"**: matéria seca, proteína, NDT, FDN (de 0 a 100), volumoso, peso por unidade.
- **"Estoque avançado"**: "Controla lote e validade", "Ponto de pedido", "Estoque máximo", "Comprar em múltiplos de", "Prazo de entrega (dias)", localização e limites só da fazenda.
- **"Embalagens de compra"**: "+ Adicionar Embalagem". Exemplo: saco com 25 kg. A nota entra em sacos e o estoque soma em quilos.
- **"Combustível e mercado"**, **"Fiscal"** (NCM, origem, CST e outros) e **"Uso e observações"** (marca, código de barras, código interno, situação).
- **"Raça do touro"**, só em produto da categoria Sêmen.

O sistema recusa:

- nome, código de barras ou código interno já usado em outro item;
- mínimo maior que o ponto de pedido, ou ponto de pedido maior que o máximo;
- estoque inicial sem depósito, sem custo ou sem lote (quando controla lote);
- validade já passada no estoque inicial;
- embalagem com quantidade zero ou repetida.

Editar: ação "Editar". Se outra pessoa salvou o mesmo item enquanto você editava, o sistema avisa e não sobrescreve. Com movimentação, não mudam a unidade, "Controla saldo em estoque" nem o desligamento de "Controla lote e validade". O saldo nunca se edita aqui.

Excluir: item sem histórico é excluído. Com histórico e sem saldo, é inativado. Com saldo, é recusado: zere o saldo antes.

### Pedir reposição de um item

1. Em "Insumos e Serviços", o item abaixo do mínimo mostra "Reposição".
2. Clique em "Solicitar Compra".
3. O sistema calcula quanto falta, já descontando o que foi pedido, e cria a solicitação em **Compras > "Solicitações de Compra"**, com prioridade alta.
4. O botão vira "Compra Solicitada" enquanto a compra está a caminho.

Para desistir, recuse ou exclua a solicitação em Compras. O botão volta.

### Lançar o saldo inicial

Onde: **"Primeiros passos" > "Lance o estoque inicial" > "Lançar saldo"**.

1. Escolha **uma** fazenda no topo. Sem depósito, a tela oferece "Cadastrar depósito".
2. Em "Saldo em", informe a data da contagem. Não pode ser futura.
3. Preencha de um destes jeitos:
   - digite na tabela e use "Adicionar linha";
   - copie da planilha, cole em "Colar da planilha" e clique em "Trazer para a tabela";
   - use "Importar arquivo CSV". O botão "Baixar modelo" traz o arquivo pronto.
4. Colunas, nesta ordem: produto, depósito, quantidade, custo unitário, unidade, lote, validade (DD/MM/AAAA).
5. Corrija as linhas marcadas com erro.
6. Clique em "Lançar saldo inicial".

Produto que não existe é criado, com a unidade da linha ou "un". Números aceitam o formato brasileiro: "1.234,56". "0.500" é lido como meio.

O sistema recusa: depósito que não existe, serviço, quantidade ou custo zero, lote vencido, item que controla lote sem lote e validade, linha repetida e **produto que já teve saldo inicial naquele depósito**. Ou grava tudo ou não grava nada.

Errou depois de gravar? Corrija por um inventário do depósito.

### Cadastrar um depósito

Onde: **Estoque > "Depósitos" > "Novo depósito"**.

1. Nome (obrigatório e único na fazenda).
2. Tipo de estrutura: Galpão Geral, Silo de Grãos/Sementes, Câmara Fria, Tanque de Líquidos, Defensivos (Controlado) ou Farmácia veterinária.
3. Em Defensivos, "Responsável Técnico (CREA)" é obrigatório.
4. "Capacidade máxima" e a unidade, se quiser acompanhar a ocupação.
5. "Categorias aceitas": vazio aceita tudo. Se marcar algumas, o sistema recusa entrada de outras.
6. "Fazenda vinculada" e "Status do ativo".
7. "Salvar Depósito".

Depósito com saldo não pode ser inativado. Depósito com histórico não muda de fazenda. Com a chave de contagem ligada, um depósito em inventário fica travado.

"Ver Detalhes" abre "Saldo Atual", "Extrato (Histórico)" e "Lotes e validades" daquele local.

### Registrar a temperatura da câmara fria

1. Em "Depósitos", mude para a visão em **lista**. O botão de temperatura só aparece nela, e só em Câmara Fria, Farmácia veterinária ou depósito com termometria.
2. Informe "Mínima", "Máxima" e "Leitura agora (°C)".
3. Leitura fora da faixa põe os lotes do depósito em "Em análise (não pode ser consumido)".
4. Para liberar, quem aprova em Estoque escreve o "Parecer da avaliação" (pelo menos 10 letras) e clica em "Liberar para uso".

### Dar entrada de uma compra sem nota

Onde: **Estoque > "Movimentações" > "Lançar entrada"**.

Use para compra de balcão ou sem nota fiscal. **Compra com nota se lança em Compras > "Notas Fiscais de Entrada"**. Não faça as duas: o estoque entraria em dobro.

1. "Motivo da Entrada": deixe "Compra sem NF".
2. "Data do Lançamento": hoje ou um dia passado.
3. "Depósito de Destino (Padrão)" e "Responsável".
4. Em cada item: insumo, quantidade e "V. Unitário". O valor já vem sugerido. Confira. Se o item controla lote, informe lote e validade. O leitor de código de barras soma 1 a cada leitura.
5. Para ter a conta no Financeiro, marque "Gerar conta a pagar desta compra" e siga a próxima seção.
6. "Confirmar Movimentação".

Os outros motivos são "Ajuste de Estoque", "Doação" e "Devolução". Só a doação pode ficar sem valor: ela entra pelo custo médio.

O sistema recusa: data futura, quantidade zero, item sem custo (menos doação), validade anterior à entrada, item que controla lote sem lote e validade, depósito em contagem e mês contábil fechado. Entrada com mais de 5 dias de atraso precisa de quem aprova em Estoque (o número de dias é configurável). Se um item falhar, nenhum é gravado.

### Gerar a conta a pagar junto com a entrada

A opção só aparece com o motivo "Compra sem NF" e para quem pode lançar no Financeiro.

1. Marque "Gerar conta a pagar desta compra".
2. Escolha o "Fornecedor" (só ativos aparecem).
3. Em "Pagamento", escolha:
   - "A prazo (fica em Contas a Pagar)": informe o "Vencimento" (vem com 30 dias);
   - "Pago na hora (já sai da conta ou do caixa)": informe "De qual conta ou caixa saiu".
4. "Forma de pagamento" e "Nº da nota ou recibo".
5. "Confirmar Movimentação".

Entrada e conta são gravadas juntas. O valor da conta é a soma dos itens. Todos os itens precisam ser da mesma fazenda. Se o pagamento na hora for recusado, a entrada fica, a conta fica em aberto e o sistema diz por quê.

Desfazer: estorne a entrada. Se a conta tem outros itens, ela diminui. Se era o último, ela é cancelada. **Conta já paga bloqueia o estorno**: estorne antes o pagamento no Financeiro.

Sem a marcação, a entrada **não** cria conta a pagar.

### Dar saída de um insumo

Onde: **Estoque > "Movimentações" > "Lançar saída"**.

1. "Motivo da Saída": "Consumo Interno" para uso normal.
2. "Data do Lançamento" e "Depósito de Origem (Padrão)".
3. "Centro de Custo (Destinação)": diz onde o dinheiro foi gasto.
   - Frota pede a máquina.
   - Pasto pede o pasto.
   - Lavoura aceita talhão, gleba ou safra.
   - Bovinocultura pede o lote ou animal. Sem isso, exige uma observação de pelo menos 10 letras.
   - Infraestrutura / Manutenção Geral não pede mais nada.
4. "Retirado por (obrigatório)".
5. Itens e quantidades. O lote pode ficar no automático: sai primeiro o que vence primeiro.
6. "Confirmar Movimentação".

O sistema recusa: consumo interno sem centro de custo, falta de quem retirou, quantidade maior que o saldo, lote vencido ou em análise, e quantidade reservada para outra finalidade. Defensivo exige "Nº Receituário Agronômico".

Remédio aplicado em animal se lança em **Sanidade**. Ração do cocho se lança em **Nutrição**. Diesel, em **Frota**. Se você der a saída aqui também, o estoque baixa duas vezes.

### Registrar perda, quebra ou vencimento

1. "Lançar saída" e motivo "Perda / Quebra" ou "Vencimento".
2. Escreva o que aconteceu em "Observações" (pelo menos 10 letras).
3. Informe quem retirou, os itens e confirme.
4. Se quiser, na lista use "Anexos (foto da perda, nota, laudo)".

Para lote vencido há um atalho em **"Lotes e validades" > "Dar baixa por vencimento"**. Ele baixa o lote inteiro, com a data de hoje.

Se a empresa definiu um limite de valor, perda, ajuste e doação acima dele só passam com quem aprova em Estoque.

### Transferir entre depósitos da mesma fazenda

1. "Movimentações" > "Transferência".
2. Escolha origem, destino, itens e quantidades.
3. "Confirmar Transferência".

Sai de um e entra no outro na hora, com o mesmo custo, lote e validade.

### Transferir entre fazendas

O destino de outra fazenda aparece na lista com "(em trânsito)".

1. Quem envia faz "Transferência" e confirma. O saldo sai da origem na data de hoje.
2. A carga fica na aba "Em trânsito".
3. No destino, outra pessoa abre a aba "Em trânsito", confere e clica em "Receber". Campo em branco vale tudo o que foi enviado.
4. Se chegou menos, digite o que chegou. A diferença vira perda em trânsito.

Quem enviou não pode receber, a não ser que ninguém mais da empresa possa. Só dá para receber entre zero e o que foi enviado. A partir de 3 dias parada, a carga mostra "Em trânsito há N dias".

Não saiu ou voltou? Quem está na origem clica em "Cancelar" e o saldo volta. Já foi recebida? Estorne a transferência na lista de movimentos: volta a carga inteira, inclusive a perda.

### Estornar um lançamento

1. Em "Movimentações", aba "Log de Movimentos", ache a linha.
2. Clique em "Estornar (Reverso)". Precisa de permissão para excluir em Estoque.

O estorno entra com a data de hoje, com a mesma quantidade e o mesmo custo, e devolve ao mesmo lote.

Se a linha veio de outro módulo, no lugar do estorno aparece "Desfazer em" e o nome do módulo:

| De onde veio                     | Onde desfazer             |
| -------------------------------- | ------------------------- |
| Nota de entrada                  | Compras, excluindo a nota |
| Nota de saída                    | Vendas, cancelando a nota |
| Abastecimento ou peça de oficina | Frota                     |
| Trato                            | Nutrição                  |
| Manejo sanitário ou reprodutivo  | Sanidade ou Reprodução    |
| Reforma de pasto                 | Pastos                    |
| Troca por insumo (barter)        | Contrato de barter        |
| Ajuste de inventário             | Nova contagem             |
| Devolução ao fornecedor          | Não se estorna por aqui   |

Também é recusado estornar um estorno, estornar entrada cujo produto já foi usado e estornar carga em trânsito (use "Cancelar").

### Ver quanto cada máquina, pasto ou lote consumiu

"Movimentações" > aba "Consumo por centro de custo". Escolha o período e a visão: "Por centro de custo", "Por máquina", "Por pasto" ou "Por lote de animais". Leia antes "Limites e pendências": as saídas manuais podem não aparecer nesse relatório.

A aba "Perdas e ajustes" lista perdas, vencimentos, faltas e sobras de inventário e perda em trânsito. As sobras aparecem, mas não entram no total perdido.

### Pedir material ao almoxarifado

Onde: **Estoque > "Requisições de materiais"**.

Quem pede:

1. Busque o item (2 letras ou mais) e informe a quantidade.
2. Escolha o destino e escreva a "Observação (para que, onde)".
3. "Enviar requisição".

Quem entrega (pode lançar em Estoque):

1. Escolha o "Depósito para atender...".
2. Deixe a quantidade em branco para entregar tudo, ou digite o que vai entregar.
3. "Atender". Na segunda entrega, "Atender o restante".
4. Faltou? "Faltou? Gerar solicitação de compra" cria o pedido com o que falta.
5. "Recusar" pede o motivo, e só vale antes da primeira entrega.

A saída já nasce com o centro de custo e com o nome de quem pediu. Se a saída for estornada, a requisição volta a ABERTA ou PARCIAL.

### Conferir a carga antes da nota

Onde: **Estoque > "Recebimento de compras"**. É opcional. Serve para quem recebe o caminhão e não lança nota.

1. "Pedido que chegou". A tela mostra o que já veio e o que falta.
2. Por item: "Recebido em bom estado", "Avariado", "Depósito" e, se controla lote, lote e validade.
3. "Data do recebimento", "Observação" e "Registrar recebimento".

**O estoque ainda não muda.** Ele entra quando a nota é lançada em Compras, e pela quantidade contada aqui.

Se a nota e a contagem não baterem, aparece "Divergência com a nota". Escreva o motivo (10 letras ou mais) e escolha:

- "Abater do fornecedor": desconta o que não veio. Pede quem aprova em Compras.
- "A falta chegou depois": dá entrada no que faltava.
- "Encerrar sem ajuste": aceita a diferença. Pede quem aprova em Compras.

"Cancelar recebimento" só funciona antes da nota. Mercadoria contada e ainda sem nota aparece em aviso na tela "Insumos e Serviços".

### Acompanhar lotes e validades

Em **"Lotes e validades"**, filtre por Todos, Vencidos, Até 30 dias, 31 a 60, 61 a 90, Acima de 90 ou Sem validade. A lista pode ser exportada.

### Consultar a ficha, a posição e o lote

- **"Ficha do item"**: escolha item, depósito e período. O quadro "Kardex" mostra cada linha com quantidade, saldo, custo médio e valor. A primeira linha é o "Saldo anterior".
- **"Posição em data"**: escolha o dia. Mostra o saldo e o valor no fim daquele dia. Use para fechar o mês.
- **"Rastreabilidade de lote"**: escolha produto e lote e clique em "Rastrear". Mostra as aplicações, com data, brinco, lote de animais, manejo e aplicador. Use se o fabricante recolher um lote.

### Fazer um inventário

Onde: **Estoque > "Inventário" > "Novo inventário"**.

1. Título, "Depósito Alvo", motivo, data (não futura) e responsável.
2. Em "Escopo e Regras": a categoria a contar, "Ajustar Saldo" ou "Apenas Conferência", contagem cega (quem conta não vê o saldo) e travar o depósito. Vem travado.
3. "Iniciar Contagem".
4. "Imprimir folha" gera a folha sem o saldo do sistema. Conte por lote. Use "Estoque zero" quando não houver nada e "+" para item que não estava na lista.
5. "Salvar contagem" guarda e permite continuar depois.
6. Informe o motivo de cada diferença: Erro de lançamento, Quebra, Vencimento, Furto ou extravio, Sobra de medida ou Outro.
7. "Confirmar e Enviar para Aprovação". **O estoque ainda não muda.**
8. Quem aprova abre a aba "Aguardando aprovação" e escolhe "Aprovar e ajustar o estoque" ou "Devolver para nova contagem".

Quem contou não aprova, a não ser que seja o único usuário da empresa. Se o administrador definiu um valor em "Inventário: aprovar só acima de (R$)", diferenças pequenas são ajustadas sem aprovação.

O saldo comparado é o da hora da contagem. Movimento lançado depois não vira diferença falsa.

"Apenas Conferência" não muda o estoque. Inventário concluído não pode ser excluído. Errou? Faça outro.

**Contagem rotativa**: em "Programar", defina "contar a cada N dias" (1 a 730) por depósito. O sistema avisa quando venceu e oferece "Iniciar contagem".

### Guardar estoque de terceiros

Para produto que está na fazenda mas não é seu.

1. No cadastro do depósito, marque "DEPÓSITO DE TERCEIROS (guarda estoque que não é nosso)" e informe o "Dono do estoque".
2. Na entrada e na saída, escreva a remessa (nota ou guia) em "Observações".

O produto entra com custo zero e fica fora do patrimônio, do custo médio e do custo do animal. Não dá para transferir entre depósito próprio e de terceiros. Depois da primeira movimentação a marca não muda.

### Ajustar os parâmetros

Só administrador. Botão "Salvar parâmetros".

| Parâmetro                                                   | O que faz                                     |
| ----------------------------------------------------------- | --------------------------------------------- |
| "Permitir saldo negativo"                                   | Recomendado desligado                         |
| "Permitir consumo de lote vencido"                          | Desligado, lote vencido só sai por vencimento |
| "Inventário: aprovar só acima de (R$)"                      | Zero: toda diferença espera aprovação         |
| "Alerta de vencimento (dias)"                               | De 1 a 365. Vem com 30                        |
| "Entrada retroativa sem aprovador (dias)"                   | Vem com 5                                     |
| "Perdas, ajustes e doações: aprovar acima de (R$)"          | Zero: não exige                               |
| "Entrada manual no estoque: exigir aprovador acima de (R$)" | Zero: não exige                               |
| "Transferência entre fazendas com recebimento"              | Recomendado ligado                            |

Os parâmetros de compra que ficam na mesma tela estão no manual de Compras.

## Regras de cálculo

**Custo médio.** Vale por depósito. Muda só na entrada.

(saldo anterior × custo médio anterior + quantidade que entrou × custo da entrada) ÷ saldo novo

Exemplo: havia 10 kg a R$ 2,00. Entraram 10 kg a R$ 4,00. Custo médio: (20 + 40) ÷ 20 = R$ 3,00. Se o saldo anterior era zero ou negativo, o custo recomeça pelo da entrada.

**Custo da saída.** Quantidade × custo médio do depósito. Exemplo: 20 kg × R$ 2,00 = R$ 40,00. Em manejo sanitário com data passada, vale o custo médio daquela data. Entrada lançada com data antiga não muda o custo das saídas que já estavam gravadas.

**Patrimônio em Insumos.** Soma de saldo × custo médio de cada depósito próprio.

**Reposição.**

- O aviso dispara no "Ponto de pedido" ou, sem ele, no "Estoque mínimo".
- O alvo é o "Estoque máximo" ou, sem ele, duas vezes o mínimo.
- Falta = alvo − saldo da fazenda − o que já foi pedido e não chegou.
- Se houver "Comprar em múltiplos de", arredonda para cima.

Exemplo: mínimo 100, máximo 400, saldo 60. Falta 340. Com múltiplos de 50, vira 350. Saldo em outra fazenda não conta. Limite próprio da fazenda vale mais que o do cadastro.

**Giro.** Consumo dos últimos 90 dias em R$ × 365 ÷ 90 ÷ patrimônio. Não entram transferência, estorno, perda, ajuste, doação nem devolução ao fornecedor. Exemplo: consumiu R$ 9.000 em 90 dias e tem R$ 18.250 guardados: 36.500 ÷ 18.250 = 2 vezes por ano.

**Cobertura.** Saldo ÷ média de saída por dia nos últimos 30 dias, arredondado para baixo. Exemplo: 85 kg com consumo de 60 kg no mês (2 por dia) dá 42 dias.

**Curva ABC.** Itens do maior para o menor valor. Os que somam os primeiros 80% são A, até 95% são B, o resto é C.

**Vencimentos.** Itens com lote que vence dentro do número de dias configurado.

**Acuracidade do inventário.** Por item: 1 − diferença ÷ o maior entre sistema e contado. A geral é a média dos itens. Exemplo: sistema 100, contado 95: 95%.

**Ocupação do depósito.** Saldo convertido para a unidade da capacidade ÷ capacidade. Produto que não dá para converter fica fora da conta.

**Perda em trânsito.** Enviado − recebido, pelo custo da origem.

## O que este módulo envia e recebe de outros

| Ação                                   | Módulo que muda      | O que muda                                     | Como desfazer                                 |
| -------------------------------------- | -------------------- | ---------------------------------------------- | --------------------------------------------- |
| Entrada com conta a pagar              | Financeiro           | Cria a conta; se pago na hora, sai do caixa    | Estornar a entrada (conta sem pagamento)      |
| Entrada sem marcar a conta             | Nenhum               | Só o estoque muda                              | Estornar a entrada                            |
| "Solicitar compra"                     | Compras              | Nova solicitação aguardando triagem            | Recusar ou excluir a solicitação              |
| Falta em requisição                    | Compras              | Nova solicitação com o que faltou              | Recusar ou excluir a solicitação              |
| Registrar recebimento                  | Compras              | A nota do pedido entra pela quantidade contada | "Cancelar recebimento" antes da nota          |
| Divergência, "Abater do fornecedor"    | Compras e Financeiro | Desconta das parcelas ou gera crédito          | Sem botão para desfazer                       |
| Saída por consumo, perda ou ajuste     | Financeiro (DRE)     | Entra no resultado do mês da saída             | Estornar a saída                              |
| Nota de entrada (vem de Compras)       | Estoque              | Entra quantidade, lote e custo                 | Excluir a nota ou devolver ao fornecedor      |
| Manejo (vem de Sanidade ou Reprodução) | Estoque              | Baixa a dose e leva o custo ao animal          | Excluir o manejo no módulo de origem          |
| Trato (vem de Nutrição)                | Estoque              | Baixa os ingredientes                          | Estornar o trato                              |
| Abastecimento e peças (vêm da Frota)   | Estoque              | Baixa diesel e peça                            | Excluir o abastecimento ou tirar a peça da OS |
| Nota de saída (vem de Vendas)          | Estoque              | Baixa o produto vendido                        | Cancelar a nota de saída                      |
| Fechar o mês no Financeiro             | Estoque              | Bloqueia lançamento com data do mês fechado    | Reabrir o mês                                 |

Lote de animais e pasto escolhidos na saída são só a destinação do gasto. A saída manual não registra manejo nem carência.

## O que foi testado

Como ler: "testado" quer dizer que a prova foi aberta e cobre o assunto. Os cenários `lote1`, `lote8` e `lote14` passaram em 24/12/2026 no banco completo. Os cenários com "pct" no nome são mais antigos e **não foram repetidos nessa data**; estão marcados como "testado antes". Os arquivos de cenário ficam em `supabase/tests`, os demais em `src`.

| Assunto                                                                     | Como foi conferido                 | Onde está a prova                                                                       | Situação                          |
| --------------------------------------------------------------------------- | ---------------------------------- | --------------------------------------------------------------------------------------- | --------------------------------- |
| Entrada com conta a pagar, a prazo e na hora; estorno; conta paga trava     | Cenário de banco e telas           | `cenario_lote8_compras.sql`; plano, Lote 8                                              | Testado                           |
| Aviso ao usuário quando o pagamento na hora falha                           | Teste automático                   | `lib/lote8Origens.test.ts`                                                              | Testado                           |
| Transferência entre fazendas: enviar, receber com perda, cancelar, estornar | Cenário de banco                   | `cenario_lote1_transferencia_e_alcada.sql`                                              | Testado                           |
| Transferência para dois destinos: ou grava tudo ou nada                     | Cenário de banco                   | `cenario_lote14_rebanho_e_estoque.sql`                                                  | Testado                           |
| Mês fechado: entrada, saída e estorno não mudam o mês                       | Cenário de banco                   | `cenario_lote8_mes_fechado.sql`                                                         | Testado                           |
| Unidade travada com histórico; estorno reabre a requisição                  | Cenário de banco                   | `cenario_lote14_p2_por_modulo.sql`                                                      | Testado                           |
| Aviso de recebido sem nota e "já recebido" na conferência                   | Cenário de banco                   | `cenario_lote14_rebanho_e_estoque.sql`, `cenario_lote14_p2_por_modulo.sql`              | Testado                           |
| Ficha e posição iguais ao saldo depois de devolução                         | Cenário de banco                   | `cenario_lote14_ano_da_fazenda.sql`                                                     | Testado                           |
| Produto novo com estoque inicial, e baixa pelo manejo                       | Uso pelas telas                    | `levantamento/05-testes-ao-vivo.md`                                                     | Testado                           |
| Lote obrigatório, centro de custo, quem retirou, máquina e pasto            | Cenário de banco                   | `cenario_estoque_pct24.sql`                                                             | Testado antes                     |
| Reposição: mínimo, máximo, múltiplo, compra a caminho, limite por fazenda   | Cenário de banco                   | `cenario_estoque_pct24.sql`, `cenario_estoque_pct24b.sql`                               | Testado antes                     |
| Inventário: motivo, trava, devolver, aprovar, saldo da hora, limite         | Cenário de banco                   | `cenario_estoque_pct24.sql`                                                             | Testado antes                     |
| Custo médio com saldo negativo e na data                                    | Cenário de banco                   | `cenario_estoque_pct24c.sql`, `cenario_estoque_pct34_custo_data.sql`                    | Testado antes                     |
| Dias de alerta de vencimento                                                | Cenário de banco                   | `cenario_estoque_pct24d.sql`                                                            | Testado antes                     |
| Entrada retroativa e troca de fazenda do depósito                           | Cenário de banco                   | `cenario_estoque_pct34_lote1.sql`                                                       | Testado antes                     |
| Limite de perda, ficha, posição, ABC, cobertura, lotes do depósito          | Cenário de banco                   | `cenario_estoque_pct34_lote2.sql`                                                       | Testado antes                     |
| Relatório de perdas, requisição, envio repetido não duplica                 | Cenário de banco                   | `cenario_estoque_pct34_lote3.sql`                                                       | Testado antes                     |
| Sai primeiro o que vence primeiro; saldo do lote; estorno por documento     | Cenário de banco                   | `cenario_estoque_urgente_pct09.sql`, `cenario_estoque_documentos_pct09.sql`             | Testado antes                     |
| Estoque de terceiros                                                        | Cenário de banco                   | `cenario_estoque_terceiros_est29.sql`                                                   | Testado antes                     |
| Limite de depósitos e produtos do plano                                     | Cenário de banco                   | `cenario_pct02_limites_estoque.sql`                                                     | Testado antes                     |
| Saldo inicial: números, colagem da planilha, recusas                        | Teste automático (regras)          | `lib/saldoInicialEstoque.test.ts`                                                       | Testado; gravação não             |
| Regras de custo e de saída do formulário                                    | Teste automático                   | `lib/estoquePct09.test.ts`, `lib/estoquePct24.test.ts`                                  | Testado                           |
| Formulário do produto: blocos recolhidos, sanidade, sêmen                   | Teste automático                   | `components/Forms/ProductForm.*.test.tsx`                                               | Testado                           |
| Leitor de código de barras                                                  | Teste automático (câmera simulada) | `components/Forms/LeitorCodigoBarras.test.tsx`                                          | Testado                           |
| Faixas de validade, atendimento parcial, contagem rotativa                  | Teste automático (contas)          | `LotesValidades.test.ts`, `requisicaoSaldo.test.ts`, `inventarioRotativoRegras.test.ts` | Testado                           |
| Conferência de carga: conversão de embalagem e campos obrigatórios          | Teste automático (conta)           | `recebimentoRegras.test.ts`                                                             | Testado, menos número com ponto   |
| Consumo por centro de custo                                                 | Teste automático (só a soma)       | `ConsumoPorCentroCusto.test.ts`                                                         | Busca dos dados não testada       |
| Temperatura                                                                 | Teste automático (só a faixa)      | `components/temperatura.test.ts`                                                        | Bloqueio e liberação não testados |
| Telas Painel, Insumos, Depósitos, Movimentações e Inventário abrem          | Teste automático com dados falsos  | `pages/Inventory/*.test.tsx`                                                            | Só a exibição                     |
| Rastreabilidade de lote com aplicações reais                                | Só o caso sem uso                  | `cenario_estoque_pct34_lote3.sql`                                                       | Não testado                       |
| Resolver divergência de recebimento                                         | Nenhuma                            | Nenhuma                                                                                 | Não testado                       |
| Saldo inicial, inventário e requisição pelas telas, do começo ao fim        | Nenhum registro                    | Nenhuma                                                                                 | Não testado                       |

## Limites e pendências

Comportamentos do sistema de hoje que merecem cuidado:

- Item com mínimo definido só no limite da fazenda aparece como crítico no Painel, mas não entra na solicitação única.
- A conta de reposição soma o saldo de depósito de terceiros. O Painel não soma.
- Transferência entre fazendas usa sempre a data de hoje, mesmo que a tela peça "Data do Lançamento".
- A exportação de Movimentações com busca não procura pelo nome do produto. A lista na tela procura.
- "Alertas de Manutenção", em Depósitos, conta depósitos inativos.
- A linha de devolução ao fornecedor pode mostrar "Estornar". O sistema recusa.

O que o módulo não faz:

- Carga em trânsito não soma no saldo de nenhuma das duas fazendas até ser recebida.
- "Em trânsito" mostra as 100 últimas transferências, e "Requisições recentes", as 50 últimas.
- Entrada com conta a pagar gera uma parcela só. Para parcelar, lance a nota em Compras.
- O saldo inicial não tem botão de desfazer. Corrige-se por inventário.

Não testado: duas pessoas lançando ao mesmo tempo no mesmo item, leitor de código de barras em celular real e volume alto de movimentações.

## Dúvidas comuns

**Recebi a mercadoria e a nota só chega amanhã. O que faço?**
Conte em "Recebimento de compras". Amanhã, ao lançar a nota, o estoque entra pela sua contagem. Se precisar usar antes, combine com quem lança a nota: o saldo só existe depois dela.

**Lancei a compra e a conta não apareceu no Financeiro. Por quê?**
A caixa "Gerar conta a pagar desta compra" não foi marcada. Estorne a entrada e lance de novo com ela marcada, ou lance a conta direto no Financeiro.

**Errei a quantidade. Posso editar?**
Não. Estorne e lance certo. O histórico guarda os dois.

**O estorno não aparece na linha. Por quê?**
Ou você não tem permissão para excluir em Estoque, ou o lançamento veio de outro módulo. Nesse caso a linha diz onde desfazer.

**O sistema diz que não há saldo, mas o produto está na prateleira.**
Confira o depósito escolhido, se o lote está vencido ou em análise e se parte está reservada. Se a prateleira estiver certa, faça um inventário.

**Fechei o mês e esqueci uma saída.**
Lance com a data de hoje, ou peça a quem fecha o mês para reabri-lo.

**Por que o custo do produto mudou sozinho?**
Entrou uma compra com outro preço. O custo é a média do que está guardado.

**Quem recebe a transferência se eu sou o único usuário?**
Você mesmo. O bloqueio só vale quando há outra pessoa habilitada.

**Posso contar o depósito sem parar o serviço?**
Pode. Desligue a trava ao criar o inventário. O sistema compara com o saldo da hora em que cada item foi contado.
