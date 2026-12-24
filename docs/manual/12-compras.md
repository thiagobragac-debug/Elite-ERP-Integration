# Compras

## O que faz

Compras cuida do caminho do insumo e do serviço, do pedido de quem precisa até a nota do fornecedor: solicitação, cotação, pedido, nota de entrada e devolução. É a **nota de entrada** que muda o resto do sistema: ela põe o produto no estoque, com o custo certo, e cria as contas a pagar. Solicitação, cotação e pedido organizam e controlam, mas não mexem em estoque nem em dinheiro.

Nenhuma etapa antes da nota é obrigatória. Uma fazenda pequena pode lançar direto a nota.

Compra de gado não é aqui. Ela fica em **Rebanho > "Compras & Entrada"**.

Telas do menu **Compras**:

- **"Painel"** (`/compras/dashboard`): economia nas cotações, compromissos em aberto e prazo de aprovação.
- **"Fornecedores"** (`/compras/fornecedores`): cadastro, histórico, bloqueio.
- **"Solicitações de Compra"** (`/compras/solicitacao`): quem precisa pede, quem decide aprova.
- **"Mapas de Cotação"** (`/compras/cotacao`): compara propostas e escolhe o vencedor.
- **"Pedidos de Compra"** (`/compras/pedido`): a ordem enviada ao fornecedor.
- **"Notas Fiscais de Entrada"** (`/compras/nota`): lançamento, conferência e devolução.

Quem tem acesso, nos perfis que o sistema cria (o administrador pode mudar):

| Perfil padrão       | Ver | Lançar | Aprovar | Excluir |
| ------------------- | --- | ------ | ------- | ------- |
| Administrador geral | sim | sim    | sim     | sim     |
| Proprietário        | sim | sim    | sim     | sim     |
| Gerente da Fazenda  | sim | sim    | sim     | não     |
| Comprador           | sim | sim    | não     | não     |
| Financeiro          | sim | não    | não     | não     |
| Contador            | sim | não    | não     | não     |
| Capataz / Vaqueiro  | não | não    | não     | não     |
| Veterinário         | não | não    | não     | não     |

"Aprovar" é o que permite: decidir solicitações, contratar uma proposta, encerrar o saldo de um pedido, aceitar nota diferente do pedido e registrar devolução.

Plano: cada tela aparece quando o plano a inclui.

## Antes de começar

1. **Fazenda** escolhida no topo. Solicitação, pedido e nota pertencem a uma fazenda.
2. **Fornecedor** cadastrado e ativo.
3. **Insumos** cadastrados no Estoque, com a unidade certa e a embalagem de compra (saco de 25 kg, por exemplo).
4. **Depósito** da mesma fazenda.
5. **Conta bancária e categorias** no Financeiro, para as contas a pagar.
6. **Configuração fiscal**: se a empresa é pessoa física ou jurídica. Isso muda as retenções.
7. **Regras de aprovação** em Administração, na Central de Aprovações, se quiser que pedidos acima de um valor dependam de aprovação.

## Como usar

### Ler o Painel

- "Saving Contratado": quanto se economizou nas cotações fechadas.
- "Exposição de Caixa": quanto falta chegar dos pedidos liberados.
- "Agilidade de Fluxo": tempo médio de aprovação.
- "Acuracidade NF x Pedido": notas com pedido que vieram sem divergência.
- "Notas sem Título a Pagar": notas lançadas sem conta. Confira se foi de propósito.
- "Funil de Suprimentos", "Requisições Recentes" e "Volume por Parceiro": resumo do andamento.

O botão "Nova requisição" abre uma solicitação.

### Cadastrar um fornecedor

Onde: **Compras > "Fornecedores" > "Novo fornecedor"**. Abre "Novo Parceiro".

1. "CNPJ / CPF". Com CNPJ, o sistema busca nome e endereço na Receita. Documento errado é recusado. O campo pode ficar vazio.
2. "Nome / Razão Social" (obrigatório).
3. "Categoria Principal". Pode digitar uma nova.
4. "O que este fornecedor entrega": Insumos, Animais, Serviços, Transporte, Corretor, Máquinas e peças, Outros.
5. Com CPF, aparece "Produtor rural pessoa física". Marque se for o caso: é o que libera a retenção de Funrural. Em "Funrural/SENAR nas compras de gado", escolha se retém deste fornecedor.
6. "Condição de pagamento padrão" e "Prazo de entrega padrão (dias)".
7. Contato e endereço. O CEP preenche a rua e a cidade.
8. "Dados Financeiros (Faturamento)": PIX, banco, agência e conta. Só aparece para quem pode ver o Financeiro ou editar fornecedores.
9. "Habilitar em todas as fazendas (Global)", ou escolha as fazendas.
10. "Salvar Parceiro".

O mesmo CPF ou CNPJ não entra duas vezes como fornecedor, com ou sem pontuação. Se ele já é **cliente**, o sistema pergunta e transforma o cadastro em cliente e fornecedor.

### Parar de comprar de um fornecedor

- **"Inativar (deixa de aparecer nas compras)"**: pede o motivo.
- **"Bloquear (impede contratar)"**: pede o motivo. Uma cotação já aberta com ele também não pode ser contratada.
- **"Reativar"**: volta ao normal.

Os dois ficam na aba "Inativos e bloqueados".

"Excluir" só funciona para cadastro sem pedido, nota, conta, cotação ou compra de animais. Com histórico, inative.

"Dossiê" mostra as notas do fornecedor. O cartão mostra o total comprado e o adiantamento disponível.

### Pedir uma compra

Onde: **Compras > "Solicitações de Compra" > "Nova requisição"**.

1. "Empresa / Unidade Solicitante", "Título" e "Requerente" (obrigatórios).
2. "Centro de Custo": segue para o pedido e para a nota.
3. "Data Limite": não pode ser passada.
4. "Prioridade": Baixa, Média, Alta ou Urgente. Alta e Urgente exigem "Justificativa".
5. "Carrinho de Itens": produto e quantidade.
6. "Enviar Solicitação".

A solicitação entra em "Aguardando Triagem". Não use os campos "Safra / Projeto" nem a área de anexos: hoje eles não são gravados.

O Estoque também cria solicitações sozinho, pelo botão "Solicitar compra". Elas aparecem com o solicitante "Estoque (reposição automática)".

### Aprovar ou recusar uma solicitação

1. Abra a aba "Aguardando Triagem".
2. "Aprovar para cotação" (observação opcional) ou "Recusar" (motivo obrigatório).

Quem abriu a solicitação não pode aprová-la, a não ser que seja administrador. Se alguém mudar os itens, o valor ou o título depois da decisão, ela volta para a triagem.

Situações:

- **"Aguardando Triagem"**: esperando decisão.
- **"Em Cotação"**: aprovada.
- **"Atendidas"**: todos os itens já têm pedido liberado. Muda sozinha. Se o pedido for cancelado, volta para "Em Cotação".
- **"Recusadas"**.

O "Dossiê" mostra o que já foi cotado e marca os itens "Não cotado".

### Cotar com fornecedores

Onde: **Compras > "Mapas de Cotação" > "Nova cotação"**.

1. "Preencher a partir de uma Solicitação de Compra aprovada", ou "Cotação avulsa (sem solicitação)". Solicitação sem aprovação não entra.
2. Confira item, quantidade e unidade. Solicitação com dois ou mais itens vira um grupo, com um mapa por item.
3. Para cada fornecedor: "Preço Unitário", "Custo Frete Total", "Prazo Entrega (Dias)", "Condição de Pagamento" e "Validade (Proposta)".
4. O sistema mostra o "CUSTO TOTAL (TCO)" e o selo "Menor custo TCO".
5. "Concluir Equalização".

São necessários pelo menos 2 fornecedores diferentes, com preço maior que zero.

### Escolher o vencedor

1. Na linha do mapa, clique em "Comparativo". Abre a "Matriz Comparativa de Fornecedores".
2. Clique em "Aprovar" na proposta escolhida e confirme em "Contratar este fornecedor?".
3. O mapa vai para "Encerrados". Na tela, ele não reabre.
4. Clique em "Gerar pedido agora", ou use depois o carrinho na linha do mapa.

Em cotação de vários itens, escolha item por item ou "Grupo inteiro", depois "Contratar escolhas" e "Gerar pedidos do grupo (um por fornecedor)".

O sistema recusa proposta vencida, sem preço ou de fornecedor bloqueado ou inativo. Pode pedir uma justificativa (15 letras ou mais) quando há poucas propostas ou quando a escolhida não é a mais barata. As duas regras ficam nos "Parâmetros do Estoque".

### Fazer um pedido de compra

Onde: **Compras > "Pedidos de Compra" > "Nova ordem"**, ou a partir da cotação.

1. "Origem (Cotação)": se vier de cotação, fornecedor, itens, preço, frete e prazo já entram.
2. "Data de Emissão" e "Previsão de Entrega" (obrigatória, não antes da emissão).
3. "Número do Pedido (OC)": em branco, o sistema numera (PC-000001). Número repetido é recusado.
4. Fornecedor (ativo) e itens.
5. "Tipo de Frete", "Frete" e "Desconto Global".
6. Sem cotação e acima do limite da empresa, preencha "Justificativa da compra sem cotação" (15 letras ou mais).
7. "Gerar Pedido".

**O pedido não cria conta a pagar.** A tela mostra parcelas, conta bancária e "Gerar Financeiro", mas hoje isso não é gravado. A conta nasce da nota. Também não são gravados "Natureza da Operação" e as instruções de entrega: se forem importantes, escreva nas observações.

Preço acima do cotado só pode ser gravado por quem aprova.

Situações do pedido:

| Situação             | O que quer dizer                                         |
| -------------------- | -------------------------------------------------------- |
| Aguardando aprovação | Passou do valor da regra. Está na Central de Aprovações  |
| Liberado             | Pode receber nota. Mostra os dias restantes ou de atraso |
| Recebido parcial     | Chegou uma parte                                         |
| Recebido             | Chegou tudo, ou o saldo foi encerrado                    |
| Cancelado            | Não recebe mais nota                                     |

Quem decide se precisa de aprovação é o sistema, pelo valor. Mudar itens, valor, frete ou fornecedor de um pedido liberado o devolve para aprovação, se houver regra para aquele valor. Pedido com nota não pode mais ser alterado.

Desfazer:

- **"Cancelar pedido"**: com motivo, enquanto não houver nota.
- **"Encerrar saldo"**: no pedido parcial, quando o resto não vem mais. Pede motivo e permissão de aprovar.
- **Excluir**: recusado se já há nota ou recebimento.

### Lançar uma nota de entrada

Onde: **Compras > "Notas Fiscais de Entrada" > "Lançar nota"**.

**PASSO 01, "Metadados Fiscais"**

1. Se tiver o arquivo da nota, use "Importar XML". Ele preenche fornecedor, itens, valores e parcelas.
2. Confira "Empresa Destino", "Emissão", "Fornecedor Emissor", "Número da Nota", "Série" e "Modelo Fiscal".
3. "Vincular Ordem de Compra": traz só o que falta chegar do pedido.
4. "Recebimento conferido": se a carga foi contada no Estoque, já vem marcado.

No XML, cada item precisa ser ligado a um produto seu. O que já foi ligado antes para o mesmo fornecedor vem certo. O resto vem como sugestão e precisa de "Confirmar". Se a unidade for diferente, informe quanto vem na embalagem. Fornecedor novo: "Cadastrar Agora". Nota de devolução ou complementar é recusada. Nota de gado é avisada: lance em Compras de Animais.

**PASSO 02, "Conferência de Estoque (Itens)"**

1. Por item: depósito, quantidade, embalagem, preço, despesa, desconto e, se controla lote, lote e validade.
2. "Frete da nota (R$)", "Outras despesas (R$)", "IPI (R$)", "ICMS-ST (R$)" e "Desconto da nota (R$)". Entram no custo do produto.
3. "Centro de custo (para onde vai o gasto)". Vem do pedido, quando existe.
4. Em nota só de serviço, "Apropriar o custo a": lote, pasto ou máquina. No pasto, o valor é dividido pelas cabeças que estão nele.

**PASSO 03, "Contas a Pagar"**

1. "Condição": "À Vista" vence na data da entrada. "Parcelado / A Prazo" gera as datas de 30 em 30 dias, que você pode mudar.
2. "Meio de Pagamento", "Categoria financeira" e "Parcelas" (até 48).
3. "Gerar Financeiro" fica ligado. Desligar pede confirmação e motivo.
4. "Processar Entrada".

O que é gravado, tudo junto ou nada:

- a nota e os itens;
- a entrada no estoque, com lote e custo;
- as contas a pagar e as guias de imposto retido;
- a nova situação do pedido.

O sistema recusa:

- nota repetida (mesmo número, série, modelo e fornecedor) ou chave repetida;
- chave sem 44 números;
- emissão no futuro;
- pedido de outro fornecedor, pedido que ainda aguarda aprovação ou depósito de outra fazenda;
- item que controla lote sem lote e validade;
- entrada com data de mês contábil fechado;
- nota sem pedido acima do limite da empresa, se você não aprova em Compras;
- nota diferente do pedido, se você não aprova em Compras.

### Resolver uma nota diferente do pedido

O sistema compara a nota com o pedido e aponta: produto fora do pedido, quantidade acima, preço acima e frete acima. A empresa define a tolerância de quantidade (vem com 5%) e de preço (vem com 0%).

1. Confira com o fornecedor. Se foi erro de digitação, corrija.
2. Se a diferença é real, peça a quem aprova em Compras que lance ou aceite a nota. Fica registrado quem aceitou.

### Reter imposto na nota

**Nota de serviço.** Em "Retenções Tributárias na Fonte", informe ISS, IRRF, CSLL, PIS, COFINS e INSS. O fornecedor recebe o valor líquido e cada retenção vira uma conta a recolher. Empresa cadastrada como pessoa física não retém os federais. O ISS continua valendo.

**Compra de produtor rural pessoa física.** Marque "Reter Funrural/SENAR (produtor rural pessoa física)" e confira a "Alíquota total (%)". Só vale quando a sua empresa é pessoa jurídica e o fornecedor está marcado como produtor rural.

| Guia                        | Vencimento                                                |
| --------------------------- | --------------------------------------------------------- |
| ISS                         | Dia configurado (vem no dia 10) do mês seguinte à entrada |
| IRRF                        | Dia 20 do mês seguinte à entrada                          |
| PIS, COFINS e CSLL juntos   | Dia 20 do mês seguinte à entrada                          |
| INSS                        | Dia 20 do mês seguinte à entrada                          |
| Funrural (INSS, RAT, SENAR) | Dia 20 do mês seguinte à entrada                          |

As guias são criadas mesmo com "Gerar Financeiro" desligado. Confirme alíquotas e vencimentos com o seu contador.

### Usar um adiantamento já pago ao fornecedor

Se o fornecedor tem adiantamento em aberto, a tela da nota avisa. Lance a nota normalmente e depois compense em **Financeiro > Adiantamentos**. A nota não desconta sozinha.

### Corrigir ou excluir uma nota

**"Editar"** muda só série, emissão, chave, modelo e observações. Para mudar item, quantidade, preço ou parcela, exclua e lance de novo.

**"Excluir"** devolve tudo ao que era: tira o produto do estoque, cancela as contas (ficam marcadas com "nota excluída"), reabre o pedido e volta o custo da última compra. Pede permissão para excluir em Compras.

A exclusão é recusada quando:

- há parcela paga. Estorne o pagamento no Financeiro antes;
- há adiantamento compensado. Estorne a compensação antes;
- já houve devolução ou crédito do fornecedor;
- o produto já foi usado;
- a nota veio de uma compra de animais. Desfaça a compra em Rebanho.

### Devolver ao fornecedor

Onde: **Compras > "Notas Fiscais de Entrada"**, ação "Devolver ao fornecedor". Precisa aprovar em Compras.

1. Informe a quantidade de cada item, na unidade do estoque, e o lote, se houver.
2. Escreva o "Motivo" (10 letras ou mais).
3. "Registrar devolução".

O que acontece:

- o produto sai do estoque com a data de hoje;
- o valor é descontado das parcelas em aberto, da última para a primeira;
- as guias de imposto ainda não pagas diminuem na mesma proporção;
- se a nota já foi paga, vira crédito em **Financeiro > Adiantamentos**, para usar na próxima compra;
- se a guia já foi paga, ela não muda e o sistema avisa o valor;
- se o mês da compra está fechado, o mês não muda. O desconto entra como crédito já usado nas parcelas.

Limite: o que veio na nota, menos o já devolvido e o que nunca chegou. Parcela paga em parte faz a devolução ser recusada: acerte o pagamento antes.

Não há botão para desfazer uma devolução. Confira antes de registrar. Frete e despesas da nota não voltam no crédito. A nota fiscal de devolução para o fornecedor é emitida fora do sistema.

### Ajustar as regras de compra

Só administrador, em "Parâmetros do Estoque", na configuração de módulos da Administração:

| Parâmetro                                                            | O que faz                                  |
| -------------------------------------------------------------------- | ------------------------------------------ |
| "Conferência da nota: tolerância de quantidade (%)"                  | Vem com 5                                  |
| "tolerância de preço (%)"                                            | Vem com 0. Vale também para o preço cotado |
| "Compra sem cotação: exigir justificativa acima de (R$)"             | Zero: não exige                            |
| "Cotação: mínimo de propostas sem justificar"                        | De 1 a 5                                   |
| "Exigir justificativa ao contratar proposta que não é a mais barata" | Compara o custo total                      |

O valor a partir do qual a nota sem pedido precisa de aprovador e as regras de aprovação de pedidos ficam na Central de Aprovações.

## Regras de cálculo

**Custo total da proposta.** Preço × quantidade + frete. Exemplo: 100 sacos × R$ 80,00 + R$ 500,00 = R$ 8.500,00. Em grupo, o frete do fornecedor é somado uma vez, no primeiro item.

**Economia da cotação ("Saving").** Média do custo total das propostas − custo total da contratada. Só conta com 2 propostas ou mais. Exemplo: 10 unidades a R$ 100,00 e a R$ 120,00. Média R$ 1.100,00, contratada R$ 1.000,00, economia R$ 100,00.

**Total do pedido.** Itens + frete − desconto. Para decidir se precisa de aprovação, vale o maior entre esse total e a soma dos itens mais o frete.

**Exposição de Caixa.** Pedidos liberados e parciais − notas já lançadas deles. Exemplo: pedido de R$ 100,00 com nota de R$ 40,00 deixa R$ 60,00.

**Custo do produto no estoque.** (valor do item + parte do frete, IPI, ICMS-ST e despesas − parte do desconto) ÷ quantidade na unidade do estoque. Exemplo: 1.000 kg por R$ 1.000,00, com IPI 50, ICMS-ST 120, seguro 10 e frete 20, dá R$ 1.200,00 ÷ 1.000 = R$ 1,20 por kg.

**Tolerância.** Pedido de 30.000 kg com 5% aceita até 31.500 kg, somando todas as notas do pedido.

**Valor líquido do serviço.** Total − retenções. Exemplo: R$ 10.000,00 com ISS 500 e INSS 1.100: o fornecedor recebe R$ 8.400,00 e nascem duas guias.

**Funrural.** O SENAR é 0,2% da nota. O resto da alíquota é dividido em 12 partes de INSS e 1 de RAT. Exemplo: 1,5% sobre R$ 10.000,00 = R$ 150,00, sendo SENAR R$ 20,00, INSS R$ 120,00 e RAT R$ 10,00.

**Parcelas.** Valor dividido igual, com os centavos na última. Exemplo: R$ 100,00 em 3 vezes: 33,33, 33,33 e 33,34.

**Mês da compra.** A conta pertence ao mês da emissão da nota. Se esse mês já foi fechado, vale a data de entrada.

**Valor devolvido.** Quantidade × preço da nota, já com o desconto dela. Exemplo com Funrural de 1,5%: nota de R$ 1.000,00, devolução de 40%. São R$ 400,00: R$ 394,00 saem das parcelas do fornecedor e R$ 6,00 das guias. Sobram R$ 591,00 e R$ 9,00.

**Efeito no resultado (DRE).** Compra de produto para estoque não é despesa. Vira custo quando o produto é usado. Serviço é despesa na hora. Devolução diminui a compra e não conta como consumo.

## O que este módulo envia e recebe de outros

| Ação                                   | Módulo que muda        | O que muda                                                  | Como desfazer                        |
| -------------------------------------- | ---------------------- | ----------------------------------------------------------- | ------------------------------------ |
| Solicitação, cotação                   | Nenhum                 | Só organiza                                                 | Recusar ou excluir                   |
| Pedido acima da regra                  | Central de Aprovações  | Entra na fila                                               | Cancelar o pedido                    |
| Pedido liberado                        | Estoque                | Aparece em "Recebimento de compras" e desconta da reposição | Cancelar ou encerrar o saldo         |
| Nota com produto                       | Estoque                | Entra quantidade, lote, custo médio                         | Excluir a nota ou devolver           |
| Nota com "Gerar Financeiro"            | Financeiro             | Cria as parcelas em Contas a Pagar                          | Excluir a nota (sem parcela paga)    |
| Nota com imposto retido                | Financeiro             | Cria as guias a recolher                                    | Excluir a nota                       |
| Nota de serviço com destino            | Rebanho, Pastos, Frota | O custo vai para o lote, o pasto ou a máquina               | Excluir a nota                       |
| Devolução, nota em aberto              | Estoque e Financeiro   | Sai o produto, caem parcelas e guias                        | Sem botão para desfazer              |
| Devolução, nota paga                   | Estoque e Financeiro   | Sai o produto, nasce crédito em Adiantamentos               | Sem botão para desfazer              |
| "Solicitar compra" (vem do Estoque)    | Compras                | Nova solicitação                                            | Recusar ou excluir                   |
| Recebimento conferido (vem do Estoque) | Compras                | A nota entra pela quantidade contada                        | Cancelar o recebimento antes da nota |
| Compra de animais (vem do Rebanho)     | Compras                | Pode gerar uma nota nesta lista                             | Desfazer a compra em Rebanho         |
| Fechar o mês (Financeiro)              | Compras                | Recusa entrada com data do mês fechado                      | Reabrir o mês                        |

## O que foi testado

Como ler: "testado" quer dizer que a prova foi aberta e cobre o assunto. Os cenários `lote8` e `lote14` passaram em 24/12/2026 no banco completo. Os cenários com "pct" no nome são mais antigos e **não foram repetidos nessa data**; estão marcados como "testado antes". Os arquivos de cenário ficam em `supabase/tests`, os demais em `src/pages/Purchasing`, salvo indicação.

| Assunto                                                                     | Como foi conferido       | Onde está a prova                                                                                         | Situação      |
| --------------------------------------------------------------------------- | ------------------------ | --------------------------------------------------------------------------------------------------------- | ------------- |
| Nota de entrada gerando estoque e conta                                     | Cenário de banco e telas | `cenario_lote8_compras.sql`; plano, rotina de 24/12                                                       | Testado       |
| Nota com emissão em mês fechado                                             | Cenário de banco e telas | `cenario_lote8_compras.sql`; plano, Lote 8                                                                | Testado       |
| Devolução: parcial, total, com Funrural, nota paga, nota mista, mês fechado | Cenário de banco         | `cenario_lote8_compras.sql`                                                                               | Testado       |
| Devolução com aviso de imposto já recolhido                                 | Cenário de banco e telas | `cenario_lote8_compras.sql`; plano, Lote 8                                                                | Testado       |
| Devolver ou excluir nota não muda o mês fechado                             | Cenário de banco         | `cenario_lote8_mes_fechado.sql`                                                                           | Testado       |
| Devolução não distorce ficha nem posição do estoque                         | Cenário de banco         | `cenario_lote14_ano_da_fazenda.sql`                                                                       | Testado       |
| Pedido com recebimento não se exclui; o que já chegou aparece               | Cenário de banco         | `cenario_lote14_p2_por_modulo.sql`                                                                        | Testado       |
| Tolerâncias, produto fora do pedido, aceite do aprovador                    | Cenário de banco         | `cenario_pct25_compras.sql`                                                                               | Testado antes |
| Custo com IPI, ICMS-ST, seguro e frete                                      | Cenário de banco         | `cenario_pct25_compras.sql`                                                                               | Testado antes |
| Chave da nota inválida ou repetida                                          | Cenário de banco         | `cenario_pct25_compras.sql`                                                                               | Testado antes |
| ISS, INSS e Funrural, empresa jurídica e física                             | Cenário de banco         | `cenario_pct25_compras.sql`                                                                               | Testado antes |
| Vencimento das guias de IRRF e de PIS, COFINS e CSLL                        | Lido no código           | Nenhuma                                                                                                   | Não testado   |
| Solicitação vira atendida quando todos os itens têm pedido                  | Cenário de banco         | `cenario_pct25_compras.sql`                                                                               | Testado antes |
| Aprovação de pedido por valor, edição que volta para a fila                 | Cenário de banco         | `cenario_pct06_alcadas.sql`                                                                               | Testado antes |
| Triagem da solicitação e limite de nota sem pedido                          | Cenário de banco         | `cenario_pct06_alcadas.sql`                                                                               | Testado antes |
| Parcelas numeradas e agrupadas                                              | Cenário de banco         | `cenario_estoque_pct24e.sql`                                                                              | Testado antes |
| Quem vê e grava os dados bancários do fornecedor                            | Cenário de banco         | `cenario_pct04_dados_bancarios.sql`                                                                       | Testado antes |
| Custo em um pasto, dividido por cabeça                                      | Teste automático         | `utils/apropriacaoNota.pasto.test.ts`                                                                     | Testado       |
| Leitura do XML: embalagem, dois lotes, outro destinatário, IPI              | Teste automático         | `src/utils/parseNFeXML.fixtures.test.ts`                                                                  | Testado       |
| Ligar item do XML ao produto                                                | Teste automático         | `src/components/Forms/InsumoEntryTable.test.tsx`                                                          | Testado       |
| Cotação: validade, agrupar itens, contratar o grupo                         | Teste automático         | `utils/cotacao.validade.test.ts`, `utils/cotacaoGrupo.test.ts`, `components/QuotationGroupModal.test.tsx` | Testado       |
| Contas do Painel: economia e exposição                                      | Teste automático         | `utils/dashboard.test.ts`                                                                                 | Testado       |
| Limite do que dá para devolver                                              | Teste automático         | `utils/devolucao.test.ts`                                                                                 | Testado       |
| Mesmo CNPJ com e sem pontuação                                              | Teste automático         | `utils/documento.test.ts`                                                                                 | Testado       |
| Textos dos avisos de aprovação e divergência                                | Teste automático         | `utils/alcada.test.ts`, `utils/divergenciaPedido.test.ts`                                                 | Testado       |
| Justificativa por poucas propostas ou proposta mais cara                    | Nenhuma                  | Nenhuma                                                                                                   | Não testado   |
| Preço do pedido acima do cotado                                             | Nenhuma                  | Nenhuma                                                                                                   | Não testado   |
| Cancelar pedido e encerrar saldo                                            | Nenhuma                  | Nenhuma                                                                                                   | Não testado   |
| Abater do fornecedor a falta contada no recebimento                         | Nenhuma                  | Nenhuma                                                                                                   | Não testado   |
| Da solicitação à nota, tudo pelas telas                                     | Nenhum registro          | Nenhuma                                                                                                   | Não testado   |
| Cadastro, bloqueio e exclusão de fornecedor pelas telas                     | Nenhum registro          | Nenhuma                                                                                                   | Não testado   |

Existe um teste chamado `purchase-flow.test.tsx` que cita compra, estoque e pagamento. Ele usa respostas simuladas e não preenche o formulário, por isso não conta como prova desse caminho.

## Limites e pendências

Comportamentos do sistema de hoje que merecem cuidado:

- **Pedido:** "Gerar Financeiro", condição, parcelas, conta bancária, natureza e instruções de entrega aparecem e não são gravados.
- **Solicitação:** "Safra / Projeto" e a área de anexos não são gravados.
- **Cotação com pedido cancelado:** o mapa continua ligado ao pedido cancelado. Não dá para gerar outro pedido por ele nem excluí-lo. Exclua o pedido cancelado para liberar.
- **Busca:** em pedidos e notas, só procura pelo número. Em cotações, só pelo item. Em solicitações, só pelo título ou código. O texto do campo promete mais.
- **Filtros:** em pedidos, fornecedor e "Apenas Atrasados" não têm efeito. Em notas, fornecedor e situação também não.
- **Notas:** o botão "Divergências" e a aba "Processamento Fiscal" não mudam a lista.
- **Cartões e exportação** de pedidos, notas e fornecedores consideram só a página aberta, não o total.
- **Fornecedores:** a busca não procura por categoria, e os filtros de categoria e de valor só valem na exportação.
- **Perfil só do Financeiro, sem nada de Compras,** não abre a tela de notas.
- **Dois pedidos da mesma cotação:** nada impede. Confira antes de gerar de novo.

O que o módulo não faz:

- Não emite nota de devolução nem busca notas na Receita. O XML é importado por arquivo.
- Não avalia fornecedor. O cartão "Avaliação da Rede" mostra "Sem avaliação".
- Não envia o pedido ao fornecedor por e-mail ou mensagem.

Não testado: duas pessoas lançando a mesma nota ao mesmo tempo e notas com muitas dezenas de itens.

## Dúvidas comuns

**Preciso fazer solicitação e cotação para tudo?**
Não. Dá para lançar direto a nota. A empresa pode exigir justificativa ou aprovador acima de um valor.

**Fiz o pedido e não apareceu nada em Contas a Pagar.**
É assim mesmo. A conta nasce quando a nota é lançada.

**O fornecedor entregou só uma parte.**
Lance a nota do que veio, ligada ao pedido. Ele fica "Recebido parcial". Se o resto não vier, peça para "Encerrar saldo".

**Comprei no balcão, sem nota.**
Use Estoque > "Movimentações" > "Lançar entrada", com "Gerar conta a pagar desta compra".

**Lancei a nota com preço errado.**
Exclua e lance de novo. Se já pagou ou já usou o produto, a exclusão é recusada. Nesse caso, fale com quem cuida do Financeiro.

**Paguei a nota e devolvi a mercadoria. Onde está o dinheiro?**
Virou crédito do fornecedor em Financeiro > Adiantamentos. Compense na próxima compra.

**O sistema diz que a nota é repetida.**
Já existe nota com o mesmo número, série, modelo e fornecedor, ou com a mesma chave. Procure pelo número na lista.

**Não consigo lançar: "divergência com o pedido".**
Quantidade, preço, frete ou produto não bate com o que foi pedido. Peça a quem aprova em Compras.

**O fornecedor não aparece na lista.**
Ele está inativo ou bloqueado. Veja a aba "Inativos e bloqueados".

**Onde vejo quanto já comprei de um fornecedor?**
No cartão dele, em "Volume compras", e nas notas do "Dossiê".
