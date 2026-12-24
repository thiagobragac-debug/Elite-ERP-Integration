# Achados ao escrever o manual (24/12/2026)

Ângulo novo: ler o código de cada módulo, função por função, para explicar a quem usa. Ninguém repetiu testes anteriores.

**Lido no código** quer dizer que alguém leu e apontou, sem reproduzir na tela. Antes de corrigir, reproduzir. Procurar todos os iguais e criar trava para o tipo de defeito.

## Corrigidos nesta passada (só telas)

| #   | Defeito                                                                                                                                                                      | Gravidade | Trava                                |
| --- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------- | ------------------------------------ |
| 1   | LCDPR: a lista de contas e os lançamentos usavam códigos diferentes para a mesma conta, quando havia caixa em dinheiro ou conta excluída                                     | Grave     | `lcdprMapeamento.test`               |
| 2   | Recebimento de compras: "1.500" entrava como 1,5 no estoque                                                                                                                  | Grave     | `recebimentoRegras.test`             |
| 3   | Consumo por centro de custo não mostrava a saída manual                                                                                                                      | Grave     | `travasDoManual`                     |
| 4   | Painel dizia "Sem atividades recentes" quando a leitura falhava                                                                                                              | Leve      | Mensagem de falha do painel          |
| 5   | Busca rápida não achava 7 telas do menu nem Crédito Rural                                                                                                                    | Leve      | `travasDoManual`                     |
| 6   | Inventário com 0% de acerto não aparecia em "Itens Críticos"                                                                                                                 | Leve      |                                      |
| 7   | NCM importado ficava sem pontos                                                                                                                                              | Leve      | `travasDoManual`                     |
| 8   | "Nos últimos 7 dias" em Aprovações contava todo o histórico                                                                                                                  | Leve      |                                      |
| 9   | Fluxo de Caixa mostrava "Editar" a quem só consulta                                                                                                                          | Leve      |                                      |
| 10  | Contas Bancárias dizia procurar por agência e não procurava; Crédito Rural listava conta desativada e chamava toda parcela de mensal; LCDPR chamava de líquido o valor bruto | Leve      |                                      |
| 11  | Mais 30 números com ponto no lugar da vírgula                                                                                                                                | Leve      | `quantidadeNaTela`, pela unidade     |
| 12  | Relatório de fechamento do confinamento descontava a compra duas vezes: "Custo por @" saía baixo ou negativo                                                                 | Grave     | Mesma conta da ficha e do fechamento |
| 13  | Protocolo sanitário novo recusava qualquer dose ("5 ml")                                                                                                                     | Grave     | `travasDoManual` (mesmo tipo do 7)   |
| 14  | Sessão de curral: se a pesagem fosse recusada, encerrar de novo aplicava o produto e baixava o estoque outra vez                                                             | Grave     | `CurralSessaoModal.test`             |
| 15  | "Abrir protocolo" levava a página inexistente; dois textos do fechamento do confinamento e um do calendário diziam o que o sistema não faz                                   | Leve      |                                      |

## Para o Lote 15: graves (dinheiro, estoque ou dado perdido)

| #   | Onde                                                                   | O que foi lido no código                                                                                                                                  | Precisa de banco?                |
| --- | ---------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------- |
| G1  | Pesagem em massa, sem sinal (`BatchWeightModal`, `offlineJobHandlers`) | Salvar de novo com castração ou desmama pendente pode mandar a vacina duas vezes; com sinal, vacina recusada depois do peso gravado não tem como reenviar | Não                              |
| G2  | Mover lote inteiro sem sinal (`PastureRelocateForm`)                   | O pasto dos animais muda, o do cadastro do lote não                                                                                                       | Não                              |
| G3  | Pedido de compra (`PurchaseOrder`, `PurchaseOrderForm`)                | "Gerar Financeiro", parcelas, conta, natureza e instruções aparecem na tela e não são gravados. Igual em "Safra / Projeto" e anexos da solicitação        | Decidir: gravar ou tirar da tela |
| G4  | DRE por centro de custo, regime de caixa                               | Juros e descontos de "Frota: máquina" somem ao filtrar "Frota"                                                                                            | Sim                              |
| G5  | Mês com bloqueio automático por data                                   | "Reabrir" não pede motivo                                                                                                                                 | Sim                              |
| G6  | Comissão do pedido de venda                                            | A tela envia base e vencimento, o servidor usa sempre o padrão                                                                                            | Sim                              |
| G7  | Hedge: encerrar posição                                                | O ajuste do encerramento fica sem botão para o Financeiro; encerrar no dia de um ajuste já lançado apaga a conta em aberto                                | Sim                              |
| G8  | Nota de saída parcelada com Funrural                                   | Parcelas não se refazem ao marcar a retenção e a soma acusa "Divergente"                                                                                  | Não                              |
| G9  | Compra de gado: excluir                                                | Apaga também a nota que só estava vinculada (cancelar mantém)                                                                                             | Sim                              |
| G10 | Contrato com preço a fixar                                             | Grava valor zero e nunca cai na aprovação por valor                                                                                                       | Sim                              |
| G11 | Reposição automática                                                   | Ignora mínimo definido só na fazenda; conta depósito de terceiros; compara "canceled" com "cancelled"                                                     | Sim                              |
| G12 | Transferência de estoque entre fazendas                                | A tela pede a data e grava sempre a de hoje                                                                                                               | Conferir                         |
| G13 | Mapa de cotação                                                        | Pedido cancelado continua prendendo o mapa                                                                                                                | Não                              |
| G14 | Fechar mês contábil                                                    | Aceita mês que ainda não terminou                                                                                                                         | Sim                              |
| G15 | Checklist da frota                                                     | Leitura suspeita entra na depreciação e no tempo entre falhas                                                                                             | Sim                              |
| G16 | Regras de aprovação                                                    | Permite montar várias faixas e grava só a primeira                                                                                                        | Não                              |
| G17 | Cadastro da empresa e do perfil                                        | IE, CNAE e "Escopo Territorial" não são gravados; preenche "Cultivo de Milho" quando a Receita não devolve a atividade                                    | Decidir                          |
| G18 | Ficha do ciclo de confinamento                                         | A morte some da ficha e do ciclo ativo até o fechamento, porque a baixa tira o animal do lote                                                             | Sim                              |
| G19 | "Reforço Agendado (Dias)"                                              | Aparece ao editar e ao confirmar, mas só cria reforço em manejo novo                                                                                      | Decidir                          |
| G20 | Trato sem sinal                                                        | Pula a confirmação de consumo acima de 3,5% do peso vivo                                                                                                  | Não                              |

## Para o Lote 15: leves

- Previsão de abate, ganho por dia e custo da arroba com regras diferentes entre painel, lista e ficha do animal; rendimento fixo de 50% na ficha e na exportação e de 52% no frete.
- Faixas de peso com rótulo fixo (350, 450 e 520 kg) e conta feita pela meta de cada animal.
- Modo Campo: bastão procura em todos os animais; chip de macho aceito em "Nasceu"; preparar para o campo perde o pasto do lote; produtos sem cópia no aparelho na sessão de curral.
- Sessão de curral grava tudo como vacina, mesmo vermífugo e remédio.
- Confirmar manejo sem depósito usa o mais antigo da fazenda, não o que tem saldo; trato com data passada confere o saldo de hoje.
- "Corrigir desmama" abre uma ficha sem esse campo; reservas ficam sem depósitos em "todas as fazendas"; filtro de fase do confinamento com 15 dias e 90% fixos no rótulo.
- O cenário `cenario_pct20g_trava_lote_pasto.sql` espera uma regra antiga: atualizar.
- Estornar manejo de pasto não devolve a situação anterior do pasto.
- Filtros e cartões que prometem mais do que fazem: pedidos, notas, fornecedores, "Em Andamento" em vendas, "Online/Offline" e "Acessos Hoje" em usuários.
- "Usuários ativos" na assinatura conta bloqueados.
- Auditoria exporta só a página aberta.
- Estorno oferecido e recusado pelo servidor na devolução ao fornecedor; botões de frete, bomba e cancelar compra visíveis a quem não tem permissão.
- Perfil só Financeiro não abre as notas de entrada.
- Embarque: resumo sempre em arroba; filtro usa o valor estimado; rendimento de abate por categoria anunciado e não aceito.
- Textos desatualizados: quarentena na compra, "Adiantamentos (ainda sem alçada no sistema)", custo real da máquina, `docs/pergunta-contador-barter-lcdpr.md` (Funrural).
- Dois serviços de aviso no celular usam um e-mail pessoal fixo como contato técnico. Trocar pelo contato da empresa e publicar de novo.

## Como atacar, sem entrar em laço

1. Reproduzir cada grave antes de corrigir. O que não se reproduzir sai da lista com o motivo.
2. Agrupar por tipo: **campo que aparece e não grava** (G3, G16, G17), **tela e servidor com regras diferentes** (G6, G10, G11, leves de permissão), **desfazer que apaga demais** (G7, G9), **dobro ou perda sem sinal** (G1, G2), **mês e data** (G5, G12, G14).
3. Para cada tipo, varrer o sistema todo uma vez e criar uma trava.
