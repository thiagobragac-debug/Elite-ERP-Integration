# Vendas

## O que faz

Reúne os clientes, os contratos, os pedidos e as notas de saída da fazenda. Aqui você cadastra compradores com limite de crédito, registra pedidos, controla o saldo dos contratos a termo, fixa preços e registra a nota de cada venda. A nota baixa o estoque e gera a conta a receber. A venda de gado passa pelo embarque: a nota é feita a partir do romaneio.

O sistema registra a nota para controle interno. **Ele não transmite nota à Sefaz.** Emita o documento fiscal no seu emissor e anote a chave aqui.

Telas do módulo:

| Menu                            | Endereço          | Para que serve                                           |
| ------------------------------- | ----------------- | -------------------------------------------------------- |
| Vendas > Painel                 | /vendas/dashboard | Faturado, pedidos em aberto, avisos e carteira           |
| Vendas > Clientes               | /vendas/parceiros | Cadastro, crédito, dossiê e privacidade                  |
| Vendas > Pedidos de Venda       | /vendas/pedido    | Pedidos em quadro ou lista                               |
| Vendas > Contratos & Hedge      | /vendas/contrato  | Contratos, entregas, fixações, troca e proteção de preço |
| Vendas > Notas Fiscais de Saída | /vendas/notas     | Registrar, imprimir, devolver e cancelar notas           |

Quem tem acesso:

- **Perfil:** permissão de Vendas. Clientes tem permissão própria. Pedidos, contratos e o registro das notas usam a permissão de pedidos.
- **Aprovar contrato** exige a ação de aprovar em pedidos. Quem cadastrou o contrato não pode aprová-lo.
- **Privacidade (LGPD)** só aparece para o administrador da empresa.
- **Plano:** precisa ter o módulo **Venda & CRM**. O plano pode incluir só algumas telas. Contratos, por exemplo, não está em todos os planos.

## Antes de começar

- Escolha **uma fazenda** no alto da tela para criar pedido, contrato ou nota. Com todas as fazendas abertas dá para consultar, mas não para registrar.
- Cadastre o **cliente**.
- Para vender insumo ou produção, cadastre o **produto** e tenha **saldo no depósito**.
- Para vender gado, faça primeiro o **embarque** em Rebanho > Embarques & Romaneios.
- Confira na **Configuração fiscal** o percentual de Funrural na venda e se o adiantamento do cliente desconta do limite de crédito.

## Como usar

### Ler o painel

- **Faturado no ano:** notas de saída não canceladas mais acertos de romaneio que ainda não têm nota. Pedido não entra.
- **Pipeline Ativo:** valor dos pedidos pendentes do ano.
- **Carteira de Parceiros:** total de cadastros e quantos estão ativos. Conta todos os parceiros, inclusive fornecedores.
- **Pedidos Entregues:** quantidade do ano.
- **Caixa de ajuste da B3:** soma dos ajustes lançados nas posições de Mercado > Calculadora de Base.
- **Pontos de atenção em vendas:** pedidos em aberto, referência de mercado, seu último acerto, parcelas previstas nos contratos em 30 dias e alertas de preço que dispararam nos últimos 7 dias.

### Cadastrar um cliente

1. Em **Vendas > Clientes**, clique em **Novo cliente**.
2. Digite o **CNPJ / CPF**. Com CNPJ, a lupa busca os dados na Receita. O CEP também preenche o endereço.
3. Informe **Nome / Razão Social**. É o único campo obrigatório.
4. Preencha contato, telefone, e-mail e endereço, se tiver.
5. Em **Situação**, deixe **Ativo**.
6. Informe o **Limite de crédito (R$)**. Vazio quer dizer sem limite.
7. Informe, se quiser, tipo de cliente, prazo padrão de pagamento e dados bancários.
8. Escolha se o cliente aparece em todas as fazendas ou só em algumas.
9. Clique em **Salvar Parceiro**.

O sistema recusa CPF ou CNPJ inválido e documento já cadastrado como cliente. Se o documento já existe como fornecedor, ele pergunta se quer unir os dois cadastros. Ao aceitar, os dados digitados passam a valer. Fornecedor bloqueado não pode ser unido.

Situações:

- **Ativo:** pode comprar.
- **Inativo:** some das listas de venda e mantém o histórico.
- **Bloqueado:** pedido e nota são recusados.

### Entender a lista de clientes

Cada cliente mostra faturamento, valor em aberto, último negócio e situação de pagamento:

| Situação     | O que quer dizer           |
| ------------ | -------------------------- |
| NOVO         | Não tem conta a receber    |
| ADIMPLENTE   | Nada vencido               |
| EM ATRASO    | Vencido há até 30 dias     |
| INADIMPLENTE | Vencido há mais de 30 dias |

O aviso de risco aparece quando o cliente comprou alguma vez e está há mais de 90 dias sem comprar. O botão **Dossiê** mostra os títulos, o limite usado e o adiantamento disponível.

### Excluir ou tirar um cliente de uso

Cliente com pedido, nota, contrato ou conta a receber não pode ser excluído. Edite e mude a situação para **Inativo**.

### Atender um pedido de privacidade (LGPD)

1. No cliente, clique em **Privacidade (LGPD)**.
2. Registre a finalidade e a base legal, ou clique em **Exportar dados do titular (JSON)**.
3. Para apagar os dados pessoais, clique em **Anonimizar cadastro** e confirme.

A anonimização não tem volta. É recusada se houver conta em aberto ou animal rastreado desse titular ainda no rebanho. Se ele vendeu animais rastreados, o sistema agenda a ação para depois da guarda de 5 anos.

### Fazer um pedido de venda

1. Em **Vendas > Pedidos de Venda**, clique em **Novo pedido**.
2. Escolha o **Cliente / Comprador**. Se houver vencido ou limite estourado, a tela avisa.
3. Deixe o número vazio para o sistema gerar (PV-0001 em diante) ou digite o seu.
4. Informe a data do pedido e a entrega prevista.
5. Adicione os itens: produto, quantidade, preço e desconto. Pelo menos um é obrigatório.
6. Se o pedido faz parte de um contrato, escolha em **Contrato (opcional)**.
7. Informe forma de pagamento, transporte e comissão, se houver.
8. Clique em **Salvar Pedido**.

A tela mostra a margem, com o custo médio do estoque. Item sem custo cadastrado fica fora da conta e a tela diz quantos são.

O sistema recusa:

- número repetido;
- total zero;
- cliente bloqueado;
- venda a prazo acima do limite de crédito. À vista e Pix não passam por essa conferência. "A combinar" também não.

O pedido não baixa estoque e não gera conta. Isso acontece na nota.

Para gerar a comissão é preciso escolher o **Comissionado (corretor)**. Só o percentual não basta.

### Acompanhar e faturar os pedidos

A aba **Em Andamento** mostra pendentes e cancelados. A aba **Entregues** mostra os concluídos. Você escolhe entre quadro e lista.

1. No quadro, clique em **Faturar** no pedido pendente.
2. A nota abre com cliente, contrato e itens do pedido.
3. Escolha o depósito de saída de cada item e registre a nota.

Se faturar só uma parte, o pedido continua pendente e a próxima nota traz só o que falta. O pedido vira **Entregue** quando as notas cobrem todos os itens. Não dá para marcar entregue à mão.

### Corrigir, cancelar ou reabrir um pedido

- **Editar** permite mudar o pedido. Item que já saiu em nota não pode ter a quantidade reduzida abaixo do faturado.
- **Cancelar** só funciona sem nota ativa.
- **Reabrir** devolve o cancelado para pendente.
- **Excluir** é recusado se houver nota ativa.
- Pedido entregue só volta a pendente quando a nota é cancelada.

### Registrar um contrato

1. Em **Vendas > Contratos & Hedge**, clique em **Novo contrato**.
2. Escolha o tipo, informe o **Número do Contrato** e escolha o parceiro, cliente ou fornecedor.
3. Informe produto, **Volume Total** e **Unidade** (arroba, cabeça, kg, saca, tonelada ou unidade).
4. Escolha o **Mecanismo de Preço**:
   - **Preço Fixo Fechado:** volume × preço dá o valor do contrato.
   - **A Fixar na Entrega:** o preço é fixado aos poucos.
   - **Referência de Bolsa (B3/CBOT).**
5. Em **Entrega e preço**, preencha o que foi combinado: janela de entrega, tolerância, multa, base do preço, rendimento mínimo, praça, indexador, diferencial de base e prazo de pagamento.
6. Informe a data de início e a data limite. As duas são obrigatórias.
7. Clique em **Registrar Contrato**.

Quando você clica em **Fechar negócio** em Mercado > Ofertas por praça, este formulário já abre preenchido.

O sistema recusa contrato fixo sem valor, prazo final antes do início, percentual fora de 0 a 100 e contrato sem parceiro.

### Aprovar contratos acima de um valor

1. Quem pode aprovar clica em **Alçada** e define o valor de corte. Vazio ou zero desliga a aprovação.
2. Contrato de venda com valor igual ou maior fica **Aguarda aprovação**.
3. Outra pessoa com permissão clica em **Aprovar contrato** ou **Rejeitar contrato**. A rejeição pede motivo, com pelo menos 5 letras.

Contrato sem aprovação não recebe pedido, nota, fixação nem parcela no cronograma. Mudar valor, volume, preço, cliente ou termos de entrega manda o contrato para aprovação de novo.

Contrato a fixar é gravado com valor total zero, então a alçada por valor não o segura.

### Acompanhar a execução do contrato

Clique em **Execução: entregas e fixações** na linha do contrato.

- **Entregas:** contratado, entregue e saldo. O entregue vem das notas ligadas ao contrato. Na venda de gado, depois do acerto vale o peso do acerto, e só conta se o romaneio tiver nota ligada ao contrato.
- **Fixações de preço:** em contrato a fixar ou de bolsa, informe data, quantidade e preço e clique em **Fixar**. A tela mostra o preço médio.
- **Cronograma de recebimento:** programe datas e valores ou divida o saldo em parcelas mensais. É só previsão: não gera conta a receber.
- **Barter:** registre produtos que entram como pagamento. Clique em **Receber** quando chegarem. Se for produto do estoque, escolha o depósito. O valor vira crédito do cliente.
- **Hedge:** anote as operações de proteção do contrato e o preço de ajuste do dia. É controle interno. Nada é enviado à bolsa ou à corretora.

O contrato fecha sozinho quando o entregue chega ao mínimo combinado (contratado menos a tolerância). Se for a fixar, o volume entregue também precisa estar fixado. Se uma nota for cancelada e o entregue cair, ele volta a ficar vigente.

Para fechar antes, clique em **Encerrar contrato** e escreva o motivo, com pelo menos 5 letras. **Reabrir contrato** desfaz.

Contrato com nota, fixação ou outro vínculo não pode ser excluído. Encerre em vez de excluir.

### Simular uma proteção de preço

Clique em **Simulação hedge**. Escolha o produto, o instrumento, a quantidade, o preço atual, o alvo e o custo. A tela mostra cinco cenários, de queda de 20% a alta de 20%. A simulação não grava nada.

### Registrar a nota de venda de produtos

1. Em **Vendas > Notas Fiscais de Saída**, clique em **Registrar nota**.
2. Confira a empresa, a natureza da operação e a data de emissão.
3. Escolha o **Parceiro / Destinatário**.
4. Escolha o pedido e o contrato, se houver.
5. Informe o transporte. Em frete CIF com valor, escolha a transportadora do cadastro para gerar a conta a pagar.
6. Se o comprador retém Funrural, marque a caixa. O valor é sugerido pela Configuração fiscal e pode ser corrigido.
7. Se já emitiu o documento, anote a chave de acesso, o CFOP e a data de autorização.
8. Confira os itens e o depósito de saída de cada um.
9. Escolha **À Vista** ou **Parcelado / A Prazo**, com até 48 parcelas.
10. Clique em **Registrar Nota**.

O que o sistema grava, tudo de uma vez:

- a nota, com número interno. Não é o número da NF-e;
- a saída do estoque;
- as contas a receber, pelo valor líquido;
- a comissão do pedido e o frete CIF no Contas a Pagar;
- o pedido como entregue, se foi todo faturado;
- o volume entregue no contrato.

O sistema recusa:

- item de estoque sem depósito ou sem saldo;
- parcelas que não somam o líquido da nota;
- cliente bloqueado;
- parcela a prazo acima do limite de crédito;
- chave de acesso inválida ou já usada;
- venda de gado sem romaneio.

### Registrar a nota de venda de gado

1. O romaneio precisa ter o número da GTA.
2. Em **Registrar nota**, escolha o destinatário e o **Romaneio de Venda de Animais**.
3. O valor vem do romaneio. Você não digita itens.
4. Clique em **Registrar Nota**.

A nota pode sair em dois momentos:

- **No embarque:** sai pelo valor estimado. A conta a receber nasce na chegada, já ligada à nota.
- **Depois do acerto:** sai pelo bruto mais bonificações, com o Funrural do acerto.

Se a nota saiu no embarque e o acerto deu mais, o romaneio volta a aparecer para emitir o **complemento**, só da diferença. Se o acerto deu menos, a tela avisa a diferença e você trata com o contador.

O sistema cria o pedido correspondente, já entregue. A conta a receber não duplica: é a do romaneio.

### Anotar o documento fiscal depois

1. Na nota, clique em **Anotar documento fiscal (chave, CFOP)**.
2. Cole a chave de 44 números. O sistema confere o dígito e mostra número e série.
3. Clique em **Anotar documento**.

### Registrar uma devolução

1. Na nota, clique em **Devolução**.
2. Informe a quantidade devolvida de cada item e o motivo, com pelo menos 5 letras.
3. Clique em **Registrar devolução**.

O produto volta ao estoque. O valor abate as parcelas em aberto, da última para a primeira. O que sobrar vira crédito do cliente. A comissão pendente cai na mesma proporção. O frete não muda. O sistema não emite nota de devolução.

Nota de gado não tem devolução. Use o estorno da conclusão do romaneio.

### Cancelar uma nota

1. Na nota, clique em **Cancelar nota**.
2. Escreva o motivo, com pelo menos 5 letras, e confirme.

O estoque volta, as contas pendentes são canceladas e o pedido volta a pendente. Comissão e frete pendentes também são cancelados. Na nota de gado, a conta a receber continua, porque pertence ao romaneio.

É recusado se já houve recebimento, se a comissão ou o frete já foi pago ou se a nota tem devolução. Só nota cancelada pode ser excluída.

### Imprimir

**Imprimir espelho (sem valor fiscal)** gera uma folha de conferência. Não substitui a NF-e. Se a janela não abrir, libere pop-ups no navegador.

## Regras de cálculo

**Faturado no ano.** Notas não canceladas + valor bruto dos acertos sem nota. Exemplo: notas de R$ 80.000 e um acerto sem nota de R$ 50.000 dão R$ 130.000.

**Limite de crédito.** Contas em aberto − adiantamentos (se a configuração mandar descontar) + nova venda a prazo. Se passar do limite, recusa. Exemplo: limite R$ 100.000, em aberto R$ 70.000, venda de R$ 40.000. Total R$ 110.000, recusado.

**Total do item.** Quantidade × preço − desconto.

**Margem do pedido.** Receita dos itens com custo − custo médio − comissão.

**Entrega do contrato.** Kg de carcaça, tonelada e arroba (15 kg) são convertidos entre si. Exemplo: 1.500 kg de carcaça são 100 @. Peso vivo nunca vira arroba. Cabeça só soma em contrato por cabeça. O que não converte aparece como "Fora da conta".

**Mínimo de entrega.** Contratado × (1 − tolerância). Exemplo: 300 @ com 5% de tolerância fecham com 285 @.

**Multa estimada.** Só depois da janela vencida e só sobre o que passou da tolerância. Exemplo: 300 @, tolerância de 5%, entregues 280 @, R$ 300 a arroba e multa de 2%: faltam 5 @ além da faixa. 5 × 300 × 2% = R$ 30,00. É informativa e não gera conta.

**Preço médio fixado.** Soma de quantidade × preço ÷ quantidade fixada.

**Resultado do hedge do contrato.** (Preço travado − preço de ajuste) × arrobas − custos. Exemplo: travado a 320, ajuste a 310, 660 @ e custo de R$ 200: 10 × 660 − 200 = R$ 6.400.

**Comissão do pedido.** Valor da nota × percentual. Na base líquida, desconta o Funrural antes. Exemplo: R$ 10.000 × 2% = R$ 200.

**Parcelas da nota.** Divide por igual, a cada 30 dias da emissão. Os centavos ficam na última. Datas e valores podem ser corrigidos.

## O que este módulo envia e recebe de outros

| Ação                                     | Módulo que muda      | O que muda                               | Como desfazer                 |
| ---------------------------------------- | -------------------- | ---------------------------------------- | ----------------------------- |
| Registrar nota de produto                | Estoque              | Saída no depósito                        | Cancelar a nota               |
| Registrar nota de produto                | Financeiro           | Contas a receber                         | Cancelar a nota               |
| Registrar nota com comissão ou frete CIF | Financeiro           | Contas a pagar                           | Cancelar a nota, se não pagas |
| Registrar nota de gado                   | Financeiro           | Liga a nota à conta do romaneio          | Cancelar a nota               |
| Registrar nota                           | Contratos            | Volume entregue                          | Cancelar a nota               |
| Devolução                                | Estoque e Financeiro | Entrada, abatimento e crédito do cliente | Não há botão para desfazer    |
| Receber barter                           | Estoque e Financeiro | Entrada do produto e crédito do cliente  | Não há botão nesta tela       |
| Recebe do Rebanho                        | Notas e contratos    | Romaneio, acerto e volume                | Estornar o romaneio           |
| Recebe de Mercado                        | Contratos            | Oferta aceita preenche o contrato        | Excluir o contrato            |
| Recebe de Mercado                        | Painel               | Ajustes da B3 e alertas de preço         | Ver Mercado                   |

## O que foi testado

| Assunto                                                               | Como foi conferido                  | Onde está a prova                                                                                              | Situação                                           |
| --------------------------------------------------------------------- | ----------------------------------- | -------------------------------------------------------------------------------------------------------------- | -------------------------------------------------- |
| Faturado do painel sem contar duas vezes                              | Teste automático                    | faturado.test.ts                                                                                               | Testado                                            |
| Chave de acesso                                                       | Teste automático e cenário de banco | chaveAcesso.test.ts, cenario_pct35b_nota_comissao_documento.sql                                                | Testado                                            |
| Conversão, tolerância, multa e fechamento do contrato                 | Teste automático e cenário de banco | contratoEntrega.test.ts, cenario_pct26c_multa_fora_da_faixa.sql, cenario_pct26b_encerrar_contrato.sql          | Testado                                            |
| Valor fixado, proteção contra exclusão, documento de cliente repetido | Cenário de banco                    | cenario_pct35b_contratos.sql                                                                                   | Testado                                            |
| Pedido só vira entregue com nota; mudança de termos reabre aprovação  | Cenário de banco                    | cenario_pct26_contrato_pedido_hedge.sql                                                                        | Testado                                            |
| Pedido com nota não reduz item nem cancela                            | Cenário de banco                    | cenario_lote14_venda_e_financeiro.sql                                                                          | Testado                                            |
| Comissão do pedido                                                    | Cenário de banco                    | cenario_pct35b_pedido_comissionado.sql                                                                         | Testado, sem conferir base e vencimento escolhidos |
| Nota e cancelamento: permissões, contas e estoque                     | Cenário de banco                    | cenario_pct04_ven02_nota_saida.sql, cenario_pct04_cancelar_nota_estoque.sql                                    | Testado                                            |
| Devolução e comissão da devolução                                     | Cenário de banco                    | cenario_pct35b_devolucao.sql, cenario_pct35c_devolucao_comissao.sql, cenario_pct35b_cancelar_com_devolucao.sql | Testado                                            |
| Nota no embarque, complemento e contrato no acerto                    | Cenário de banco e teste automático | cenario_lote14_venda_e_financeiro.sql, notaDoRomaneio.test.ts                                                  | Testado                                            |
| Hedge do contrato                                                     | Teste automático e cenário de banco | hedgeContrato.test.ts, cenario_pct35b_hedge.sql                                                                | Testado                                            |
| Contratos e hedge pelas telas                                         | Nunca testado                       | O levantamento registra que ficou de fora                                                                      | Não testado                                        |
| Nota no embarque e complemento pelas telas                            | Nunca testado                       | Sem registro                                                                                                   | Não testado                                        |
| Cadastro de cliente pelas telas e união com fornecedor                | Nunca testado                       | Sem registro                                                                                                   | Não testado                                        |
| Barter                                                                | Nunca testado                       | Não achei cenário                                                                                              | Não testado                                        |
| Impressão do espelho                                                  | Nunca testado                       | Sem registro                                                                                                   | Não testado                                        |

## Limites e pendências

- O sistema não emite, não transmite e não cancela nota na Sefaz.
- **Comissão do pedido:** a tela deixa escolher a base (bruto ou líquido) e o vencimento, mas a gravação não leva essas duas escolhas. Vale sempre o padrão: líquido e acompanhando cada parcela recebida.
- **Funrural em nota parcelada:** as parcelas são montadas antes do Funrural e não se refazem quando você marca a retenção. Ajuste os valores para somarem o líquido, ou troque o número de parcelas para recalcular. A tela pode mostrar "Divergente" mesmo com a soma certa, porque compara com o total sem o desconto.
- Ao unir cliente com fornecedor, a pergunta mostra o novo nome em branco. O nome gravado é o digitado.
- O valor de contrato em dólar é somado e mostrado como se fosse em reais. Não há conversão.
- As listas de contratos e de notas mostram os 500 registros mais recentes. A de pedidos, os 1.000 mais recentes.
- A tela de notas mostra os botões para quem tem gravação em Vendas, mas o servidor confere a permissão de pedidos.
- Retenções de serviço e Funrural devem ser conferidos com o contador.

## Dúvidas comuns

**Fiz o pedido e a conta não apareceu no Financeiro. Por quê?**
A conta nasce na nota, não no pedido. Clique em **Faturar**.

**Como vendo gado por aqui?**
Monte o embarque em Rebanho > Embarques & Romaneios. Depois registre a nota escolhendo o romaneio. O sistema recusa nota de gado sem romaneio.

**Por que não consigo marcar o pedido como entregue?**
Porque isso só acontece com a nota registrada.

**A nota daqui vale para a fiscalização?**
Não. É controle interno. O documento fiscal sai do seu emissor. Anote a chave na nota.

**O cliente estourou o limite. O que faço?**
Receba à vista, aumente o limite no cadastro ou baixe o que está em aberto.

**O contrato não soma a entrega. Por quê?**
A nota pode não estar ligada ao contrato, o romaneio pode estar sem nota ou a nota pode estar em unidade que não converte, como peso vivo em contrato por arroba. Veja "Fora da conta" na execução.

**Cancelei a nota do gado. A conta a receber some?**
Não. Ela é do romaneio. Para desfazer a venda, estorne a conclusão do romaneio.

**Posso excluir um contrato antigo?**
Só se ele não tiver nota, fixação ou outro vínculo. Nos demais casos, encerre.
