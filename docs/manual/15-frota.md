# Máquinas e frota

## O que faz

Controla tratores, caminhões, picapes, motos e implementos da fazenda: quanto trabalham, quanto diesel gastam, quando precisam de revisão, quanto custam por hora ou por km e para qual lote ou pasto esse custo vai. O que é lançado aqui baixa estoque, gera conta a pagar ou a receber e entra no custo dos animais.

No menu lateral o módulo aparece como **Máquinas** e, no topo das telas, como "Máquina & Frota".

| Menu > tela                            | Endereço                        | Para que serve                                                                         |
| -------------------------------------- | ------------------------------- | -------------------------------------------------------------------------------------- |
| **Máquinas > Painel**                  | `/frota/dashboard`              | Disponibilidade, custos e máquinas que pedem atenção                                   |
| **Máquinas > Máquinas no campo**       | `/frota/campo`                  | Lançar pelo celular, com ou sem sinal                                                  |
| **Máquinas > Máquinas & Equipamentos** | `/frota/maquina`                | Cadastro, apontamento de uso, fretes, operadores, documentos, pneus, bomba e checklist |
| **Máquinas > Abastecimentos**          | `/frota/abastecimento`          | Combustível, consumo e meta de cada máquina                                            |
| **Máquinas > Manutenções**             | `/frota/manutencao`             | Ordens de serviço e plano preventivo                                                   |
| **Campo > Abastecer**                  | `/frota/campo?tarefa=abastecer` | Atalho direto para o abastecimento pelo celular                                        |

**Abas de "Máquinas & Equipamentos":** "Máquinas", "Apontamento de uso", "Fretes", "Operadores", "Documentos", "Pneus", "Bomba interna" e "Checklist".

**Quem tem acesso:**

- O plano da empresa precisa incluir o módulo de máquinas. Veja em **Administração > Assinatura & Planos**.
- O perfil da pessoa precisa de permissão em Frota. Abastecimentos, Manutenções, Fretes e Bomba interna têm permissão própria: quem não tem não vê a tela ou a aba.
- Ver, gravar e excluir são permissões separadas.
- Lançar valores no Financeiro (pagar à vista, cobrar frete, vender máquina) exige também permissão no Financeiro.

## Antes de começar

Cadastre, nesta ordem:

1. **Fazenda**, em **Administração > Empresas & Fazendas**. Toda máquina pertence a uma fazenda.
2. **Tanque**, em **Estoque > Depósitos**, com o tipo Tanque, se a fazenda tem bomba própria. Sem tanque, só dá para lançar abastecimento em posto.
3. **Combustível**, em **Estoque > Insumos e Serviços**, e a entrada dele pela nota de compra.
4. **Fornecedores** (posto, oficina, transportadora) em **Compras > Fornecedores** e **clientes** em **Vendas > Clientes**.
5. **Máquinas** e, depois, **Operadores** com o custo por hora e a validade da CNH.

Três regras da frota ficam em **Administração > Configurações**, na parte de Rebanho:

| Campo                                     | Opções                                             | Padrão   |
| ----------------------------------------- | -------------------------------------------------- | -------- |
| "Checklist reprovado bloqueia a máquina"  | Sim, ou só abre a ordem de serviço                 | Sim      |
| "CNH vencida bloqueia o lançamento"       | Só avisa, ou recusa frete e apontamento de veículo | Só avisa |
| "Máximo que um veículo roda por dia (km)" | 100 a 5.000                                        | 1.200    |

## Como usar

### Ler o painel da frota

Abra **Máquinas > Painel**.

1. Os cartões do alto mostram "Disponibilidade agora", "Custo Lançado da Frota" (últimos 12 meses: combustível, oficina, peças, notas e depreciação), "MTBF (histórico total)" e "Preço Médio do Litro".
2. Em "Indicadores do período", escolha "Mês atual", "Últimos 30 dias" ou "Últimos 90 dias". O bloco mostra frota cadastrada, combustível, oficina, disponibilidade em horas, horas paradas, tempo entre quebras e tempo de reparo.
3. "Monitor de Saúde da Frota" mostra até quatro máquinas paradas ou com a revisão perto. Para ver todas, use "Ver ordens de serviço".
4. "Preventivas vencidas ou a vencer" mostra as seis primeiras. Use "Ver plano" para a lista completa.
5. "Atividade Operacional" mostra os seis últimos lançamentos.

Se aparecer "Não foi possível carregar os números da frota: os zeros abaixo não são reais.", clique em "Tentar de novo". Não use os números enquanto o aviso estiver na tela.

### Cadastrar uma máquina

1. Em **Máquinas & Equipamentos**, clique em "Novo ativo".
2. **Identificação Principal:** preencha o patrimônio, o nome do ativo, a classe, a categoria, a marca, o modelo, o ano e a placa ou o chassi.
3. **Operação e Controle:** escolha a fazenda, o combustível, a capacidade do tanque, a propriedade (Próprio, Alugado, Comodato ou Terceiro) e se a máquina marca horas ou quilômetros. Informe a leitura inicial.
4. Para calcular custo e depreciação, clique em "Mostrar custos, depreciação e revisão (opcional)". Ali ficam meta de consumo, valor de compra, aluguel, juros do capital, vida útil, valor de revenda, custo de referência e revisão base.
5. **Status e Observações:** escolha a situação e, se houver, a garantia.
6. Clique em "Salvar Ativo".

**Obrigatórios:** nome, categoria, marca, modelo, fazenda, propriedade e tipo de medidor. Veículo de km pede a placa. Máquina de hora pede o chassi ou número de série, menos os implementos.

**O sistema recusa:**

- placa ou patrimônio já usado por outra máquina ativa;
- máquina além do limite do plano ("Seu plano ... permite até ... máquina(s) ativa(s)"). Implemento, como grade e roçadeira, também conta no limite. Máquina baixada não conta.

**Depois de salvo:**

- o tipo de medidor não muda, e a leitura inicial fica travada. O medidor anda pelos lançamentos;
- "Inativo" só acontece pela baixa;
- com ordem de serviço em andamento, a máquina não volta a "Operacional" pelo cadastro.

**Excluir:** só máquina sem nenhum lançamento. Com histórico, o sistema recusa e pede a baixa, para preservar os custos.

### Ver o histórico e exportar

- Na lista, use a busca (nome, placa ou modelo), o filtro de classe e "Filtros Avançados".
- Alterne entre lista, cartões e "Kanban de Manutenção".
- O botão de histórico de cada máquina mostra as manutenções e os abastecimentos mais recentes, com a opção de ver todos.
- Exporte em "Excel (.CSV)", "Excel (.xlsx)" ou "PDF". Saem todas as máquinas do filtro, não só a página.

### Imprimir e usar a etiqueta QR

1. Abra a máquina para editar e clique em "Imprimir etiqueta QR".
2. Cole a etiqueta na máquina, em lugar limpo.
3. No celular, leia com a câmera. Abre a tela do campo com a máquina já escolhida.
4. Quem já está em **Máquinas no campo** pode tocar em "Ler QR da máquina".

A pessoa precisa estar com a conta aberta no aparelho. Se o celular ainda não conhece a máquina, a tela avisa e não grava: abra uma vez com sinal para baixar a lista.

### Abastecer pelo escritório

1. Em **Abastecimentos**, clique em "Novo registro".
2. Em **Dados Gerais**, escolha a origem: "Bomba Interna (Estoque)" ou "Posto Terceirizado".
3. Escolha a máquina e informe a leitura do horímetro ou hodômetro.
4. Marque "Completou o Tanque? (Tanque Cheio)" sempre que encher. Sem isso o consumo não fecha.
5. Informe a data e o responsável.
6. No posto, informe também o fornecedor, o número do recibo e "Como foi pago": na hora, a prazo ou não lançar no Financeiro.
7. Em **Combustível & Análise**, escolha o combustível, o tanque e os litros. A tela já mostra o consumo desde o último tanque cheio.
8. Salve.

**O que grava:** o abastecimento, a nova leitura da máquina, a saída do tanque (bomba interna) ou a conta do posto.

**O que recusa:**

- data futura;
- litros acima da capacidade do tanque da máquina;
- leitura menor que a do abastecimento anterior, ou maior que a de um posterior;
- leitura alta demais, até você informar o motivo (veja "Leitura suspeita");
- combustível diferente do cadastro da máquina, até você confirmar;
- tanque sem saldo;
- no posto: falta de preço, fornecedor, conta ou vencimento.

O registro fica sempre na fazenda da **máquina**. A baixa do diesel sai da fazenda do **tanque**.

**Corrigir:** a edição muda leitura, responsável, recibo, tanque cheio e fornecedor. Para trocar litros, data ou máquina, exclua e lance de novo. Ao excluir, o combustível volta ao tanque e a conta em aberto é retirada. Se a conta já foi paga, estorne o pagamento antes, no Financeiro.

### Leitura suspeita

O sistema compara a leitura nova com a última. Se a máquina teria andado mais de 24 horas por dia, ou mais de 1.200 km por dia (ajustável), ele avisa. A leitura marcada como suspeita fica fora do custo por hora, da depreciação, da conciliação do mês e do tempo entre falhas.

- "Corrigir": volta para o campo. É o caso do dígito a mais.
- "A leitura está certa": pede o motivo, que fica gravado no lançamento.

Exemplo: trator em 4.520 h há 4 dias. Hoje, até 4.616 h passa direto. Se digitarem 45.300 h, o sistema pede o motivo.

O checklist nunca é recusado por causa da leitura, porque é segurança. A leitura estranha fica marcada e não avança o medidor.

### Trocar o painel ou zerar o horímetro

1. Edite a máquina e abra "Trocar horímetro/hodômetro (painel trocado ou zerado)".
2. Informe a leitura que o painel novo mostra e o motivo.
3. Clique em "Registrar troca".

As horas antigas continuam no histórico. Revisões, plano preventivo e pneus passam para a contagem nova sozinhos.

### Conferir a bomba e o tanque

Na aba "Bomba interna":

1. Clique em "Novo fechamento".
2. Escolha o tanque, o período e as leituras inicial e final da bomba. Informe o combustível e o saldo medido no tanque, se tiver medido.
3. Salve.

O sistema compara o que passou pela bomba com o que saiu do estoque (abastecimentos, diesel levado para o comboio e requisições). Resultados: "Confere", "Saiu sem lançamento" ou "Lançado a mais". A tolerância é de 2%.

**Regras:**

- cada fechamento começa no dia seguinte e na leitura em que o anterior terminou. Fora disso, só com explicação e permissão de exclusão em Frota;
- só o último fechamento do tanque pode ser alterado ou excluído;
- depósito que não é do tipo Tanque é recusado;
- depois de sete dias sem fechar, a aba avisa.

**Acertar o estoque:** use "Gerar ajuste de estoque pela diferença do tanque". Vale uma vez por fechamento e usa o saldo atual. Se já houve ajuste, para excluir o fechamento é preciso estornar o ajuste em **Estoque > Movimentações**.

**Recebimento de diesel:** em "Recebimento de diesel e comboios", use "Conferir recebimento" para comparar os litros da nota com a régua antes e depois da descarga. Diferença acima de 0,5% fica em destaque. É só conferência: a entrada no estoque é a nota de compra.

**Comboio:** use "Marcar como comboio" no tanque que anda no veículo. Para enchê-lo, faça a transferência entre depósitos em **Estoque > Movimentações**.

### Abrir uma ordem de serviço

1. Em **Manutenções**, clique em "Nova ordem".
2. **Contexto & Ativo:** escolha a máquina, o tipo (preventiva ou corretiva), a leitura, a data de início e o responsável ou oficina. Se a máquina está na garantia, aparece um aviso.
3. **Diagnóstico & Status:** descreva o defeito ou serviço.
4. **Peças & Custos:** inclua as peças do almoxarifado, as compradas fora e a mão de obra.
5. Salve.

As peças do almoxarifado saem do estoque ao salvar. Se faltar saldo de uma peça, nada é gravado.

**Andamento da ordem:**

| Situação         | Botão para seguir                          | A máquina para?               |
| ---------------- | ------------------------------------------ | ----------------------------- |
| Aberta           | "Levar à oficina"                          | Não, ela continua trabalhando |
| Na oficina       | "Concluir OS" ou "Parar: aguardando peças" | Sim                           |
| Aguardando peças | "Retomar serviço"                          | Sim                           |
| Encerrada        | Nenhum                                     | Não                           |

Se outra pessoa mudou a mesma ordem enquanto você estava com ela aberta, o sistema recusa e pede para abrir de novo. Assim ninguém desfaz o que o outro gravou.

### Concluir a ordem de serviço

1. Na ordem, clique em "Concluir OS".
2. Confira as peças do almoxarifado e informe as peças de fora e a mão de obra de terceiros.
3. Se o mecânico é da fazenda, informe horas e valor por hora. Isso entra no custo, mas não gera conta a pagar.
4. Informe de quando a quando a máquina ficou parada, a data de conclusão, a leitura final e o responsável.
5. Para lançar no Financeiro, ligue "Gerar conta a pagar". Entram peças de fora e mão de obra de terceiros.
6. Confirme.

**Obrigatórios:** responsável, sempre; leitura do medidor, quando a ordem é preventiva.

**Desfazer:** excluir a ordem devolve as peças ao almoxarifado e volta a leitura e a contagem do plano. Com a conta já paga, estorne antes no Financeiro. Ordem concluída em mês fechado não muda, não reabre e não é excluída enquanto o mês estiver fechado.

### Montar o plano de manutenção

Na aba "Preventivas" de **Manutenções**:

1. Para começar rápido, escolha a máquina em "Plano padrão" e inclua os serviços. O sistema pergunta se eles foram feitos há pouco tempo. Se responder que não sabe, eles entram como vencidos, para alguém conferir.
2. Para incluir um serviço próprio, clique em "Novo serviço". Informe o intervalo em horas ou km, em dias, ou os dois. Vence o que chegar primeiro.
3. Quando o serviço vencer, clique em "Abrir ordem de serviço preventiva". Ao concluir a ordem, a contagem recomeça.

Plano padrão para máquina de hora: engraxar (50 h), óleo do motor e filtro (250 h), filtros de combustível e de ar (500 h), transmissão e hidráulico (1.000 h) e arrefecimento (2.000 h ou 720 dias). Para veículo de km: óleo e filtro (10.000 km ou 180 dias), alinhamento e rodízio (10.000 km), filtro de combustível (20.000 km), filtro de ar (20.000 km ou 360 dias), fluido de freio e arrefecimento (720 dias). São pontos de partida: o que vale é o manual do fabricante.

Um item pode ser pausado ou retirado. A revisão geral nasce com a máquina e não sai do plano.

### Fazer o checklist

1. Na aba "Checklist", ou no celular em "Checklist de saída", escolha a máquina, a data e o operador.
2. Marque cada item como "OK" ou "Problema". Em problema, escreva a observação.
3. Salve.

| Resultado         | O que acontece                                                                   |
| ----------------- | -------------------------------------------------------------------------------- |
| "Tudo certo"      | Só registra                                                                      |
| "Atenção"         | Item não crítico com problema: abre uma ordem de pendências e a máquina continua |
| "Não deve operar" | Item crítico reprovado: abre ordem de serviço e a máquina fica "Quebrada"        |

Novas falhas entram na ordem que já está aberta, sem criar outra. Cada tipo de máquina tem seu modelo de itens, que pode ser alterado em "Modelos".

**Máquina bloqueada** não recebe apontamento de uso da data da reprovação em diante. Para liberar:

- conclua a ordem de serviço que o checklist abriu. Concluir outra ordem (trocar a lanterna, por exemplo) não libera; ou
- edite a máquina, preencha "Quem autorizou e por quê" e clique em "Liberar máquina". A autorização fica registrada.

Checklist com ordem de serviço em andamento não pode ser excluído.

### Apontar horas ou km de uso

É o que leva o custo da máquina até o lote ou o pasto.

1. Na aba "Apontamento de uso", clique em "Novo apontamento".
2. Escolha a máquina e a data.
3. Informe o medidor inicial e o final, ou só o uso.
4. Informe a atividade e, se houver, o implemento acoplado.
5. Escolha o lote ou o pasto onde o serviço foi feito. Com os dois, o custo vai para o lote. Sem nenhum, fica como custo geral.
6. Escolha o operador. Em veículo de km, informe "Horas do motorista": sem elas, o custo do motorista não entra.
7. Salve.

**O que recusa:** data futura, medidor final menor ou igual ao inicial, mais de 24 horas da mesma máquina no dia, trato do gado sem lote ou pasto, máquina bloqueada e máquina baixada (depois da data da baixa).

**Apontamento sem custo:** acontece quando a máquina ainda não tem custo medido nem de referência. Informe o "Custo de referência" no cadastro e use o botão de recalcular. Mês fechado não muda.

**Conferir o mês:** o quadro "Conciliação do mês: medido pelo medidor × apontado" mostra quanto a máquina andou e quanto foi apontado. Acima de 10% sem apontamento, a linha fica em destaque.

**Outras funções da aba:**

- "Planejar operação": prevê horas e diesel e compara com o realizado. Acima de 110% do previsto fica em destaque.
- "Importar telemetria (CSV)": arquivo com máquina, data e leitura. A primeira leitura de cada máquina é só o ponto de partida.

### Lançar um frete

Na aba "Fretes", clique em "Novo frete" e escolha o tipo:

| Tipo                         | Para onde vai o custo                               |
| ---------------------------- | --------------------------------------------------- |
| "Compra de animais"          | Para os animais do lote                             |
| "Venda de animais"           | Despesa daquela venda. Não pesa no rebanho que fica |
| "Caminhão próprio (interno)" | Para o lote                                         |
| "Serviço a terceiros"        | Gera conta a receber e mostra a margem              |

1. Ligue o frete à compra ou ao embarque, se houver. Lote, cabeças e GTA vêm preenchidos.
2. Informe data, origem e destino.
3. Com caminhão da fazenda: escolha a máquina, o uso, o motorista e as horas dele.
4. Com transportadora: escolha a empresa e a cobrança, "Por viagem (valor fechado)", "Por km rodado", "Por cabeça" ou "Por arroba".
5. Para lançar a conta, informe o vencimento ou a conta bancária.

**O que recusa:** frete sem custo nenhum, caminhão sem uso informado, serviço a terceiros sem cliente ou valor, e valor de transportadora em compra que **já tem o frete** no custo dos animais. Nesse caso, lance aqui só o caminhão próprio.

O tipo do frete não muda depois de salvo: exclua e lance de novo. Excluir retira o apontamento do caminhão e os títulos em aberto.

O "Relatório" soma por tipo, transportadora, caminhão e destino, e exporta em CSV.

### Operadores, documentos e pneus

- **Operadores:** nome, categoria e validade da CNH e custo por hora. CNH vencida avisa. Se a regra estiver ligada nas Configurações, recusa frete e apontamento de veículo.
- **Documentos:** licenciamento, seguro, tacógrafo, garantia, IPVA, RNTRC, laudo, treinamento, exame toxicológico e outros, da máquina ou do operador, com arquivo de até 10 MB. O aviso começa 30 dias antes. "Renovar" cria o novo e arquiva o antigo. Dá para gerar a conta a pagar.
- **Pneus:** cada pneu tem histórico de instalação, rodízio, troca de máquina, recapagem, retirada e descarte. A situação vai de "Em dia" até "Trocar", pela vida prevista.

### Usar no campo, com ou sem sinal

Em **Máquinas no campo**:

1. Toque em "Abastecer", "Apontar uso da máquina", "Avisar defeito ou quebra" ou "Checklist de saída".
2. Escolha a máquina ou leia o QR. As últimas quatro usadas no aparelho aparecem em cima, a um toque.
3. Preencha o que a tela pede: litros e medidor no abastecimento, atividade e horas (ou quilômetros) no uso.
4. Confira a linha com o que já vem preenchido, como "Hoje, Tanque da sede, João". Toque em "Mudar" para trocar o dia, o tanque, o combustível, o lugar ou o nome.
5. Salve.

O tanque, o combustível, a atividade, o lugar e o nome são os últimos usados no aparelho. Na primeira vez, o nome é o da conta e, se a fazenda tem um tanque só, ele já vem escolhido.

Sem sinal, o lançamento fica guardado no aparelho e sobe sozinho quando o sinal volta. Se o servidor recusar, o registro continua guardado com o motivo: você pode corrigir e reenviar, ou descartar.

Dali só se abastece da bomba da fazenda. Abastecimento em posto é no escritório.

"Avisar defeito ou quebra" abre uma ordem corretiva. Toque nos defeitos comuns ("Pneu", "Vazamento", "Não liga") ou escreva. Marque "A máquina está parada" se ela não pode trabalhar. Tocar duas vezes não abre duas ordens.

### Dar baixa em uma máquina

1. Na lista, clique em "Dar baixa (venda, sucata, perda)".
2. Escolha o motivo: venda, sucata, perda total, devolução ou doação.
3. Informe a data, que não pode ser futura.
4. Na venda, informe o valor e o comprador. O vencimento é opcional.
5. Clique em "Confirmar baixa".

A venda gera um título em **Financeiro > Contas a Receber** e mostra o resultado: valor recebido menos o valor contábil. Ordem de serviço em andamento impede a baixa.

**Desfazer:** use "Desfazer baixa". O título em aberto é cancelado. Se já foi recebido, estorne antes. Se o plano está no limite de máquinas, o sistema recusa.

## Regras de cálculo

### Consumo

De tanque cheio a tanque cheio. Os litros do primeiro cheio não entram; os parciais do meio entram.

- Trator: cheio em 1.000 h, parcial de 50 L, cheio com 150 L em 1.020 h. Consumo = 200 ÷ 20 = **10 L/h**.
- Caminhão: cheio em 100.000 km, cheio em 100.440 km, 200 L no trecho. Consumo = 440 ÷ 200 = **2,2 km/L**.
- Média de vários trechos: soma dos litros dividida pela soma das horas. Nunca média das médias.

A comparação é com a meta da máquina ou, sem meta, com a mediana de três ou mais trechos anteriores. Até 10% pior é "Dentro do esperado", de 10% a 20% é "Atenção", acima disso é "Consumo alto". As duas faixas podem mudar no cadastro.

### Custo por hora ou por km

Só aparece com pelo menos três leituras, 30 dias de histórico e 50 h (ou 1.000 km) de uso. Soma combustível, oficina, notas, aluguel, juros do capital e depreciação, e divide pelo uso. Não inclui operador nem seguro. O quadro "Composição do custo", no cadastro, mostra também pneus, fixos e operador.

Enquanto não há custo medido, vale o custo de referência do cadastro, e o apontamento fica marcado como estimado. O sistema sugere esse valor pela depreciação, pela manutenção esperada e pelo último preço do combustível. Exemplo: trator de R$ 300.000, 12 L/h e diesel a R$ 6 = **R$ 118,50 por hora**.

### Operador

Horas da máquina × custo por hora do operador. Em veículo de km, horas do motorista × custo por hora.

Exemplo: 4 h de trator a R$ 100 com operador de R$ 25 = R$ 400 + R$ 100 = **R$ 500** para o lote.

Se a folha ou a mão de obra já é dividida entre os animais (categoria marcada para rateio no Financeiro), o operador não entra de novo.

### Divisão entre os animais

O custo do apontamento no lote é dividido por igual entre os animais que **estavam no lote naquele dia**. No pasto, é dividido conforme os dias que cada animal ficou nele depois do serviço.

### Depreciação

- Pelo uso: valor de compra × (1 − % de revenda) ÷ vida útil em horas ou km.
- Pelo tempo: o mesmo valor ÷ (anos × 12).
- Em cada mês vale a **maior** das duas, até o limite de compra menos revenda. Máquina parada também deprecia. Alugada, em comodato ou de terceiro, não.

Exemplo: trator de R$ 300.000, revenda de 25%, 10.000 h e 10 anos. Pelo uso, R$ 22,50 por hora. Pelo tempo, R$ 1.875 por mês. Num mês de 100 h, vale R$ 2.250.

Padrões, quando o cadastro está em branco:

| Tipo                      | Vida útil  | Anos | Revenda |
| ------------------------- | ---------- | ---- | ------- |
| Trator e máquinas de hora | 10.000 h   | 10   | 25%     |
| Implemento                | 5.000 h    | 10   | 10%     |
| Caminhão                  | 800.000 km | 10   | 30%     |
| Picape e utilitário       | 300.000 km | 7    | 30%     |
| Moto                      | 80.000 km  | 5    | 20%     |

### Máquina parada

Conta só o tempo na oficina, aguardando peça ou bloqueada pelo checklist. Ordem aberta com a máquina trabalhando não conta. Duas ordens ao mesmo tempo contam uma vez: das 8h às 14h e das 10h às 16h são **8 horas**, não 12.

- Disponibilidade = 100% menos horas paradas ÷ (máquinas × horas do período).
- Tempo entre quebras = horas trabalhadas ÷ ordens corretivas. Só para máquina de horímetro.
- Tempo de reparo = média das paradas das corretivas concluídas.

### Preventivas

"Vencidas": passou do intervalo em uso ou em dias. "Vencem em breve": faltam 10% do intervalo ou menos; em dias, 10% ou 7 dias, o que for maior.

### Mês do custo da oficina

O custo da ordem de serviço vai para o mês em que ela é **concluída**. Enquanto está em aberto, aparece no mês corrente.

### Valor contábil na baixa

Valor de compra menos a depreciação até a data, sem passar para baixo do valor de revenda previsto. Exemplo: trator de R$ 300.000, 12.000 h de uso, vida de 10.000 h e revenda de 20% = **R$ 60.000**.

## O que este módulo envia e recebe de outros

| Ação                                   | Módulo que muda  | O que muda                             | Como desfazer                               |
| -------------------------------------- | ---------------- | -------------------------------------- | ------------------------------------------- |
| Abastecer da bomba interna             | Estoque          | Sai diesel do tanque                   | Excluir o abastecimento                     |
| Abastecer em posto                     | Financeiro       | Conta a pagar, ou pagamento na hora    | Excluir; se pago, estornar antes            |
| Peças na ordem de serviço              | Estoque          | Sai do almoxarifado                    | Tirar a peça, cancelar ou excluir a ordem   |
| Concluir ordem com conta               | Financeiro       | Conta a pagar em "Manutenção de Frota" | Excluir a ordem; se pago, estornar antes    |
| Apontar uso em lote                    | Rebanho          | Custo dos animais que estavam no lote  | Corrigir ou excluir o apontamento           |
| Apontar uso em pasto                   | Pastos e Rebanho | Custo dos animais que usarem o pasto   | Corrigir ou excluir o apontamento           |
| Frete com transportadora               | Financeiro       | Conta a pagar                          | Excluir o frete                             |
| Serviço a terceiros                    | Financeiro       | Conta a receber                        | Excluir o frete                             |
| Vender máquina                         | Financeiro       | Conta a receber                        | "Desfazer baixa"                            |
| Documento, multa ou sinistro com valor | Financeiro       | Conta a pagar, se pedida               | Excluir o documento ou a ocorrência         |
| Ajuste pela diferença do tanque        | Estoque          | Entrada ou saída de diesel             | Estornar em Movimentações                   |
| Depreciação do mês                     | Financeiro (DRE) | Linha de depreciação                   | Corrigir valor, vida útil ou data de compra |

**Recebe de outros:** saldo e custo do diesel e das peças (Estoque), compra de animais e romaneio de embarque (para ligar o frete), horas de máquina lançadas na reforma e na adubação de pasto, e mês fechado (Administração), que impede mudar custo de período encerrado.

## O que foi testado

Os cenários de banco rodam e voltam atrás no fim: não deixam dado gravado. Em 24/12/2026 o plano registra zero falha nos cenários dos Lotes 9 e 10.

| Assunto                                                            | Como foi conferido                  | Onde está a prova                                                                                                            | Situação                         |
| ------------------------------------------------------------------ | ----------------------------------- | ---------------------------------------------------------------------------------------------------------------------------- | -------------------------------- |
| Leitura absurda, motivo, troca de painel, volta do medidor         | Cenário de banco e teste automático | `cenario_lote9_medidor.sql`, `leituraMedidor.test.ts`                                                                        | Testado                          |
| Ordem de serviço: duas pessoas, defeito repetido, conclusão, peças | Cenário de banco e teste automático | `cenario_lote9_oficina_e_tanque.sql`, `MaintenanceForm.test.tsx`, `OSClosingPanel.leitura.test.tsx`                          | Testado                          |
| Responsável e leitura obrigatórios ao concluir                     | Cenário de banco                    | `cenario_pct36_frota_mercado.sql`                                                                                            | Testado                          |
| Mão de obra própria fora da conta a pagar                          | Cenário de banco                    | `cenario_pct36c_os_mao_de_obra.sql`                                                                                          | Testado                          |
| Checklist que bloqueia e liberação                                 | Cenário de banco                    | `cenario_lote9_medidor.sql`, `cenario_pct36b_frota_medidor_e_bloqueio.sql`                                                   | Testado                          |
| Plano preventivo: concluir, reabrir, excluir                       | Cenário de banco e teste automático | `cenario_lote9_oficina_e_tanque.sql`, `planoPadrao.test.ts`                                                                  | Testado                          |
| Custo da máquina e do operador até o animal, uma vez só            | Cenário de banco                    | `cenario_lote10_frota_ate_o_animal.sql`, `cenario_frota_certificacao.sql`                                                    | Testado                          |
| Horas paradas, ordem que atravessa o mês, mês fechado              | Cenário de banco                    | `cenario_lote10_frota_ate_o_animal.sql`                                                                                      | Testado                          |
| Depreciação e valor contábil na baixa                              | Cenário de banco e teste automático | `cenario_lote10_frota_ate_o_animal.sql`, `depreciacao.test.ts`                                                               | Testado                          |
| Limite de máquinas do plano                                        | Cenário de banco                    | `cenario_lote10_frota_ate_o_animal.sql`, `cenario_pct36c_limite_e_permissoes.sql`                                            | Testado                          |
| Bomba: sequência, comboio e ajuste do tanque                       | Cenário de banco                    | `cenario_lote9_oficina_e_tanque.sql`, `cenario_lote10_frota_ate_o_animal.sql`, `cenario_lote14_p2_por_modulo.sql`            | Testado                          |
| Recebimento de diesel                                              | Cenário de banco e teste automático | `cenario_pct36c_recebimento_diesel_comboio.sql`, `DieselReceiptPanel.test.ts`                                                | Testado                          |
| Venda de máquina sem comprador é recusada                          | Cenário de banco                    | `cenario_lote14_p2_por_modulo.sql`                                                                                           | Testado                          |
| Consumo de tanque cheio a tanque cheio                             | Teste automático                    | `consumo.test.ts`                                                                                                            | Testado                          |
| Capacidade do tanque e combustível errado                          | Cenário de banco                    | `cenario_pct36_frota_mercado.sql`                                                                                            | Testado                          |
| Abastecimento com máquina e tanque de fazendas diferentes          | Cenário de banco                    | `cenario_pct36d_abastecimento_baixa_fazenda_tanque.sql`                                                                      | Testado                          |
| Frete: horas do motorista e permissões                             | Cenário de banco                    | `cenario_lote10_frota_ate_o_animal.sql`, `cenario_pct36c_limite_e_permissoes.sql`                                            | Testado                          |
| Relatório de fretes                                                | Teste automático                    | `freteRelatorio.test.ts`                                                                                                     | Testado                          |
| Documentos, CNH vencida e multas                                   | Cenário de banco                    | `cenario_pct36c_documentos_operador.sql`, `cenario_pct36c_documentos_renovar.sql`, `cenario_pct36c_ocorrencias_garantia.sql` | Testado                          |
| Pneus e lubrificantes                                              | Cenário de banco                    | `cenario_pct36c_pneu_eventos.sql`, `cenario_pct36c_lubrificantes.sql`                                                        | Testado                          |
| Operação planejada e telemetria                                    | Cenário de banco e teste automático | `cenario_pct36c_operacao_planejada.sql`, `telemetriaCsv.test.ts`                                                             | Testado                          |
| Tela do campo e fila sem sinal                                     | Teste automático                    | `CampoFrota.test.tsx`, `filaOffline.test.ts`, `useFilaPendencias.test.ts`                                                    | Testado com sinal simulado       |
| Etiqueta QR: endereço e leitura do código                          | Teste automático                    | `MachineQrLabel.test.ts`, `maquinaPorCodigo.test.ts`                                                                         | Testado; impressão e câmera, não |
| Telas de cadastro, apontamento, frete, bomba e indicadores         | Navegador, com respostas simuladas  | Lote 10 em `docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md`                                                               | Conferido sem gravar             |
| Gravar a frota pela tela no banco real                             | Nenhuma                             | Registrado no mesmo plano                                                                                                    | Não testado                      |
| Celular de verdade no campo                                        | Nenhuma                             | Registrado no mesmo plano                                                                                                    | Não testado                      |
| Desfazer a baixa cancelando o título da venda                      | Nenhuma prova aberta cobre          | Nenhuma                                                                                                                      | Não testado                      |

## Limites e pendências

- A conta de teste usada nas conferências não tem este módulo no plano. Por isso as telas foram conferidas com respostas simuladas.
- O "Monitor de Saúde da Frota" mostra só quatro máquinas, sem dizer que há mais.
- A lista de abastecimentos carrega os 1.000 mais recentes, e a de checklists, os 300.
- No abastecimento, só a leitura menor que a anterior é recusada na hora de salvar. Na digitação aparece apenas um aviso.
- "Horas" nas operações planejadas aparece também para veículo de km. Nesse caso, leia como km.
- Lubrificantes por compartimento não baixam estoque: servem para acompanhar o consumo.
- O consumo de lubrificante pode sair errado logo depois de uma troca de medidor.
- A exportação das ordens de serviço não traz a mão de obra própria.
- Quando a máquina muda de fazenda, a ordem de serviço já aberta continua na fazenda antiga.
- Pneu que volta a ser instalado recomeça a contagem de uso.
- A arroba do frete é estimada na tela com rendimento de 52%. O valor gravado usa o rendimento configurado.
- Implemento conta no limite de máquinas do plano. O dono do sistema ainda vai decidir se continua assim.
- A frota não emite CT-e nem MDF-e: os campos guardam só o número.

## Dúvidas comuns

**Esqueci de marcar "Tanque Cheio". E agora?**
Edite o abastecimento e marque. O consumo é recalculado.

**Por que o custo por hora não aparece?**
Faltam dados: três abastecimentos com leitura, 30 dias e 50 horas (ou 1.000 km). Até lá, preencha o custo de referência no cadastro.

**Por que a máquina está "Quebrada" se ninguém mexeu?**
Um checklist reprovou item crítico. Abra a máquina e veja o quadro "Máquina bloqueada".

**Concluí uma ordem e a máquina continua bloqueada.**
A ordem concluída não era a do checklist. Conclua a que foi aberta por ele ou libere com motivo.

**O operador entra no custo duas vezes, na máquina e na folha?**
Não, desde que a categoria da folha esteja marcada para rateio. Nesse caso só a folha conta. Se ela não está marcada, conta só o operador da máquina.

**O DRE de meses antigos mudou. Por quê?**
A depreciação passou a contar também pelo tempo. Máquina parada, que antes não depreciava, agora deprecia.

**Lancei no celular sem sinal. Como sei se subiu?**
Veja as pendências de envio na própria tela do campo. Se não há pendência, já subiu.

**Posso apagar uma máquina vendida?**
Não. Dê baixa: o histórico e os custos ficam, e ela deixa de contar no plano.
