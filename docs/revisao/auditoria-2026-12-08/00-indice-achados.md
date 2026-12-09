# Índice dos achados — auditoria 08–09/12/2026

Gerado a partir dos relatórios desta pasta. Para ler um achado: abrir o relatório na linha indicada e ler ~30 linhas.
"Ver" aponta o achado principal quando dois relatórios descrevem o mesmo problema (corrigir uma vez só).

**Total: 373** — P0: 24 · P1: 128 · P2: 188 · P3: 33

| Sev. | ID | Pacote | Esf. | Conf. | Achado | Onde ler | Ver |
|---|---|---|---|---|---|---|---|
| P0 | REB-01 | PCT-14 | M | conf. | Custo do animal no dossiê é rateado pelo número de cabeças de hoje e ignora o período em que ele esteve no lote | [01-rebanho-lotes-pastos-pesagem.md:120](01-rebanho-lotes-pastos-pesagem.md) |  |
| P0 | REB-02 | PCT-19 | G | conf. | Lote e pasto são dimensões desligadas: a lotação em UA/ha fica errada | [01-rebanho-lotes-pastos-pesagem.md:140](01-rebanho-lotes-pastos-pesagem.md) |  |
| P0 | REP-01 | PCT-10 | P | conf. | Indicadores da estação de monta errados: consulta cortada em 1.000 linhas e toque de anos seguintes contado | [02-sanidade-reproducao-protocolos.md:461](02-sanidade-reproducao-protocolos.md) |  |
| P0 | SAN-01 | PCT-10 | M | conf. | Editar manejo trocando o produto grava nome de um produto e estoque/custo de outro | [02-sanidade-reproducao-protocolos.md:102](02-sanidade-reproducao-protocolos.md) |  |
| P0 | SAN-02 | PCT-10 | P | conf. | Confirmar manejo agendado sem dose baixa 1 unidade de estoque por animal | [02-sanidade-reproducao-protocolos.md:116](02-sanidade-reproducao-protocolos.md) |  |
| P0 | ROM-01 | PCT-14 | M | conf. | A margem da venda ignora o custo dos tratos e perde os custos de lote depois da conclusão | [03-nutricao-confinamento-compra-venda-gado.md:426](03-nutricao-confinamento-compra-venda-gado.md) | INT-01 |
| P0 | EST-01 | PCT-14 | M | conf. | Margem do romaneio: custo de nutrição é sempre zero | [04-estoque-compras.md:132](04-estoque-compras.md) |  |
| P0 | EST-02 | PCT-09 | M | conf. | Transferência sem lote escolhido chega ao destino sem lote e sem validade | [04-estoque-compras.md:147](04-estoque-compras.md) |  |
| P0 | FIN-01 | PCT-08 | P | conf. | Adiantamento em dinheiro não grava: a restrição do extrato perdeu a origem "ADIANTAMENTO" | [05-vendas-financeiro-relatorios.md:304](05-vendas-financeiro-relatorios.md) |  |
| P0 | FIN-02 | PCT-08 | M | conf. | Fluxo de Caixa mostra só 20 títulos e o saldo projetado sai errado | [05-vendas-financeiro-relatorios.md:320](05-vendas-financeiro-relatorios.md) |  |
| P0 | FRO-01 | PCT-11 | M | conf. | Custo por hora/km sai inflado: custo de 365 dias dividido pelo uso entre duas leituras | [06-frota-mercado.md:98](06-frota-mercado.md) |  |
| P0 | FRO-02 | PCT-11 | M | conf. | Média de consumo calculada de três formas, duas erradas; caminhão nunca aparece com consumo alto | [06-frota-mercado.md:116](06-frota-mercado.md) |  |
| P0 | SAAS-01 | PCT-01 | M | conf. | Trocar de plano concede o plano antes do pagamento e a função quebra ao gravar a fatura | [07-admin-saas-onboarding.md:117](07-admin-saas-onboarding.md) |  |
| P0 | SAAS-02 | PCT-01 | M | conf. | O webhook de pagamento não reconhece nenhum pagamento | [07-admin-saas-onboarding.md:133](07-admin-saas-onboarding.md) |  |
| P0 | SAAS-03 | PCT-01 | P | conf. | Segundo webhook sem validação de assinatura marca fatura como paga e reativa o tenant | [07-admin-saas-onboarding.md:150](07-admin-saas-onboarding.md) |  |
| P0 | SAAS-04 | PCT-01 | M | conf. | Checkout de cartão é simulado e trafega o número do cartão pelo servidor | [07-admin-saas-onboarding.md:160](07-admin-saas-onboarding.md) |  |
| P0 | SAAS-05 | PCT-02 | M | conf. | O teste grátis nunca expira na tela, o servidor bloqueia em silêncio e a tela de bloqueio é um beco sem saída | [07-admin-saas-onboarding.md:175](07-admin-saas-onboarding.md) |  |
| P0 | SAAS-06 | PCT-02 | G | conf. | Não existe motor de inadimplência: nada vence, nada bloqueia de verdade e nada reativa | [07-admin-saas-onboarding.md:192](07-admin-saas-onboarding.md) |  |
| P0 | INT-01 | PCT-14 | P | conf. | Margem do romaneio em Vendas omite nutrição e sanidade de lote | [08-integracoes-entre-modulos.md:160](08-integracoes-entre-modulos.md) |  |
| P0 | INT-02 | PCT-14 | G | conf. | Não existe custo único do animal; seis fórmulas divergentes | [08-integracoes-entre-modulos.md:175](08-integracoes-entre-modulos.md) |  |
| P0 | INT-03 | PCT-08 | M | conf. | Compensação parcial de adiantamento reduz o valor do título | [08-integracoes-entre-modulos.md:199](08-integracoes-entre-modulos.md) |  |
| P0 | INT-04 | PCT-14 | M | conf. | Custo do animal morto ou baixado some do custo por arroba | [08-integracoes-entre-modulos.md:213](08-integracoes-entre-modulos.md) |  |
| P0 | INT-05 | PCT-08 | P | conf. | Apagar ou cancelar título com adiantamento compensado deixa o adiantamento consumido | [08-integracoes-entre-modulos.md:223](08-integracoes-entre-modulos.md) |  |
| P0 | INT-06 | PCT-12 | P | conf. | Painel executivo: rebanho, recebido e "EBITDA" lidos errado | [08-integracoes-entre-modulos.md:233](08-integracoes-entre-modulos.md) |  |
| P1 | REB-03 | PCT-04 | P | conf. | Cinco RPCs de movimentação não conferem a permissão do perfil (perfil só-leitura move animais e grava pesagem) | [01-rebanho-lotes-pastos-pesagem.md:161](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-04 | PCT-20 | M | conf. | Editar o animal muda lote e pasto por UPDATE direto (sem histórico e sem regra); no dossiê a mesma edição é descartada e | [01-rebanho-lotes-pastos-pesagem.md:175](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-05 | PCT-20 | M | conf. | Não existe data de entrada do animal: pesagem antiga é recusada e "dias na fazenda" conta do dia do cadastro | [01-rebanho-lotes-pastos-pesagem.md:191](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-06 | PCT-13 | P | conf. | Brinco de manejo é único para sempre no tenant (vendidos e mortos seguram o número) | [01-rebanho-lotes-pastos-pesagem.md:209](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-07 | PCT-13 | P | conf. | O campo "Bastão RFID" da pesagem em massa procura pelo brinco visual; a leitura do bastão nunca encontra o animal | [01-rebanho-lotes-pastos-pesagem.md:223](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-08 | PCT-13 | M | conf. | Animal cadastrado manualmente como "Quarentena" nunca sai da quarentena | [01-rebanho-lotes-pastos-pesagem.md:239](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-09 | PCT-13 | P | suspeita | Pesagem e manejo sanitário são aceitos em animal morto, vendido ou abatido | [01-rebanho-lotes-pastos-pesagem.md:253](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-10 | PCT-20 | M | conf. | Castração não tem tela: a coluna `castrado` nunca é gravada | [01-rebanho-lotes-pastos-pesagem.md:266](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-11 | PCT-20 | M | conf. | Categorização: novilha pesada vira "Vaca", macho inteiro de corte vira "Boi Magro" e não há faixa etária (era) | [01-rebanho-lotes-pastos-pesagem.md:282](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-12 | PCT-20 | G | conf. | Baixa de animal: sem estorno, sem peso nem valor, "Descarte" tratado como saída e nenhum reflexo em custo, estoque ou fi | [01-rebanho-lotes-pastos-pesagem.md:298](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-13 | PCT-19 | M | conf. | Movimentação de pasto é feita no navegador, em várias gravações soltas, e depende de permissão de outra tela; o históric | [01-rebanho-lotes-pastos-pesagem.md:314](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-14 | PCT-20 | G | conf. | GMD tem quatro janelas e fórmulas diferentes; a de 30 dias não serve para gado a pasto e não há intervalo mínimo | [01-rebanho-lotes-pastos-pesagem.md:329](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-15 | PCT-20 | G | conf. | O fechamento mensal do rebanho não é uma evolução de rebanho e trava pouca coisa | [01-rebanho-lotes-pastos-pesagem.md:345](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-16 | PCT-19 | G | conf. | Manejo de pastagem só grava uma linha de auditoria: sem produto, dose, área, custo nem baixa de estoque | [01-rebanho-lotes-pastos-pesagem.md:360](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-17 | PCT-13 | P | conf. | Remanejar para lote de outra fazenda deixa o animal no pasto da fazenda antiga e só pede uma caixa "GTA confirmada" | [01-rebanho-lotes-pastos-pesagem.md:375](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-18 | PCT-15 | G | conf. | Lote não tem fechamento: "Finalizar" só troca o status | [01-rebanho-lotes-pastos-pesagem.md:390](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REB-19 | PCT-19 | G | conf. | Rotação de piquetes é um calendário teórico; ocupação e descanso reais não são medidos; não há altura de entrada e saída | [01-rebanho-lotes-pastos-pesagem.md:404](01-rebanho-lotes-pastos-pesagem.md) |  |
| P1 | REP-02 | PCT-22 | G | conf. | Estação de monta não tem matrizes expostas, lotes nem touros: "vaca exposta" é deduzida do evento de cobertura | [02-sanidade-reproducao-protocolos.md:476](02-sanidade-reproducao-protocolos.md) |  |
| P1 | REP-03 | PCT-22 | M | conf. | Diagnóstico de gestação dentro do protocolo não registra idade gestacional nem método: previsão de parto errada em monta | [02-sanidade-reproducao-protocolos.md:493](02-sanidade-reproducao-protocolos.md) |  |
| P1 | REP-04 | PCT-22 | G | conf. | Ressincronização não é executável: o motor não tem etapa condicionada ao resultado do diagnóstico | [02-sanidade-reproducao-protocolos.md:507](02-sanidade-reproducao-protocolos.md) |  |
| P1 | REP-05 | PCT-22 | G | conf. | Não existe desmama: a matriz fica "Lactação" para sempre e o bezerro nunca é desmamado | [02-sanidade-reproducao-protocolos.md:522](02-sanidade-reproducao-protocolos.md) |  |
| P1 | REP-06 | PCT-22 | G | conf. | Faltam os indicadores que resumem a cria (natalidade, desmama, kg desmamado por vaca exposta, idade ao primeiro parto, c | [02-sanidade-reproducao-protocolos.md:537](02-sanidade-reproducao-protocolos.md) |  |
| P1 | REP-07 | PCT-22 | M | conf. | Bezerro gerado no parto: gemelar cria um só, raça copia a da mãe, sem pesagem de nascimento, e parto em lote não cria be | [02-sanidade-reproducao-protocolos.md:559](02-sanidade-reproducao-protocolos.md) |  |
| P1 | REP-10 | PCT-10 | P | conf. | `register_reproduction_events_batch` existe no banco e não está em nenhuma migration | [02-sanidade-reproducao-protocolos.md:601](02-sanidade-reproducao-protocolos.md) |  |
| P1 | SAN-03 | PCT-04 | M | conf. | Permissão por tela cruzada entre Sanidade e Reprodução | [02-sanidade-reproducao-protocolos.md:133](02-sanidade-reproducao-protocolos.md) |  |
| P1 | SAN-04 | PCT-21 | M | conf. | Etapa de protocolo sanitário sem produto vinculado grava manejo sem carência, sem estoque e sem custo | [02-sanidade-reproducao-protocolos.md:147](02-sanidade-reproducao-protocolos.md) |  |
| P1 | SAN-05 | PCT-21 | M | conf. | Manejo aplicado por protocolo perde a natureza (vacina/vermífugo) e some da cobertura vacinal | [02-sanidade-reproducao-protocolos.md:162](02-sanidade-reproducao-protocolos.md) |  |
| P1 | SAN-06 | PCT-21 | G | conf. | Calendário sanitário: casa por texto, usa o lote atual e esconde quem passou da idade sem vacinar | [02-sanidade-reproducao-protocolos.md:178](02-sanidade-reproducao-protocolos.md) |  |
| P1 | SAN-07 | PCT-21 | M | conf. | Lote e validade do frasco são texto livre; o estoque baixa de outro lote | [02-sanidade-reproducao-protocolos.md:202](02-sanidade-reproducao-protocolos.md) |  |
| P1 | SAN-08 | PCT-21 | G | conf. | Não existe caso clínico: sem diagnóstico, desfecho, morbidade nem mortalidade por lote | [02-sanidade-reproducao-protocolos.md:218](02-sanidade-reproducao-protocolos.md) |  |
| P1 | CONF-01 | PCT-15 | M | conf. | O fechamento do ciclo é calculado no navegador e gravado sem conferência | [03-nutricao-confinamento-compra-venda-gado.md:208](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | CONF-02 | PCT-15 | G | conf. | Custo do ciclo incompleto e sem resultado (margem por cabeça e por @) | [03-nutricao-confinamento-compra-venda-gado.md:218](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | CONF-03 | PCT-15 | M | conf. | Sem mortalidade, entradas e saídas parciais no ciclo | [03-nutricao-confinamento-compra-venda-gado.md:228](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | CPA-01 | PCT-18 | M | conf. | Compra de gado não trata Funrural/Senar na aquisição de produtor pessoa física | [03-nutricao-confinamento-compra-venda-gado.md:302](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | CPA-02 | PCT-18 | G | conf. | Não há acerto da compra pelo peso de chegada nem tratamento de morte por conta do vendedor | [03-nutricao-confinamento-compra-venda-gado.md:312](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | NUT-01 | PCT-13 | P | conf. | Lote em quarentena não consegue receber trato | [03-nutricao-confinamento-compra-venda-gado.md:74](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | NUT-02 | PCT-23 | G | conf. | Não existe leitura de cocho, sobra, previsto × fornecido nem trato por horário | [03-nutricao-confinamento-compra-venda-gado.md:84](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | NUT-03 | PCT-12 | M | conf. | Conversão alimentar e consumo médio misturam sal mineral/suplemento com dieta total | [03-nutricao-confinamento-compra-venda-gado.md:94](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | PNL-01 | PCT-15 | M | conf. | "Custo por @" é custo acumulado ÷ arrobas em estoque; não existe custo da @ produzida; margem mistura categorias e ignor | [03-nutricao-confinamento-compra-venda-gado.md:580](03-nutricao-confinamento-compra-venda-gado.md) | INT-08 |
| P1 | ROM-02 | PCT-13 | P | conf. | Transferência sem fazenda de destino é baixada como "Abate" | [03-nutricao-confinamento-compra-venda-gado.md:436](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | ROM-03 | PCT-13 | M | conf. | A lista de animais para embarque corta em 1.000 (sem paginação) e traz todas as pesagens de cada animal | [03-nutricao-confinamento-compra-venda-gado.md:446](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | ROM-04 | PCT-18 | G | conf. | Acerto com o frigorífico só pelo total do lote: sem peso de carcaça por animal, classificação nem preço por categoria | [03-nutricao-confinamento-compra-venda-gado.md:456](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P1 | ROM-05 | PCT-17 | M | conf. | Romaneio concluído não pode ser estornado | [03-nutricao-confinamento-compra-venda-gado.md:466](03-nutricao-confinamento-compra-venda-gado.md) | INT-11 |
| P1 | COM-01 | PCT-06 | M | conf. | Alçada do pedido de compra é contornável por quatro caminhos | [04-estoque-compras.md:603](04-estoque-compras.md) |  |
| P1 | COM-02 | PCT-06 | P | conf. | A triagem da solicitação é pulada ao abrir uma cotação | [04-estoque-compras.md:630](04-estoque-compras.md) |  |
| P1 | COM-03 | PCT-25 | G | conf. | Solicitação com vários itens vira cotação de um item só | [04-estoque-compras.md:645](04-estoque-compras.md) |  |
| P1 | COM-05 | PCT-25 | M | conf. | O recebimento não confere a nota contra o pedido | [04-estoque-compras.md:676](04-estoque-compras.md) |  |
| P1 | COM-06 | PCT-25 | M | conf. | IPI, ICMS-ST e seguro da nota ficam fora do custo do estoque | [04-estoque-compras.md:694](04-estoque-compras.md) |  |
| P1 | COM-07 | PCT-16 | M | conf. | Títulos da nota nascem sem categoria, documento e data de emissão | [04-estoque-compras.md:710](04-estoque-compras.md) | FIN-08 |
| P1 | COM-08 | PCT-08 | P | conf. | Excluir a nota apaga título já compensado em parte por adiantamento | [04-estoque-compras.md:726](04-estoque-compras.md) |  |
| P1 | COM-11 | PCT-04 | G | suspeita | Compras: isolamento por fazenda e permissão de leitura só na tela | [04-estoque-compras.md:772](04-estoque-compras.md) |  |
| P1 | COM-16 | PCT-25 | G | conf. | Importação do XML: unidade trocada sem conversão, lote e validade ignorados, nota de outro destinatário aceita | [04-estoque-compras.md:853](04-estoque-compras.md) |  |
| P1 | COM-17 | PCT-25 | M | conf. | Retenções da nota de serviço não geram as guias; "Conta de origem" é descartada | [04-estoque-compras.md:876](04-estoque-compras.md) |  |
| P1 | COM-18 | PCT-25 | P | conf. | Funrural retido sem saber se o comprador é obrigado, e repartido 1,2 / 0,1 / 0,2 qualquer que seja a alíquota | [04-estoque-compras.md:891](04-estoque-compras.md) |  |
| P1 | EST-03 | PCT-09 | P | conf. | Saída com lote informado aceita quantidade acima do saldo do lote | [04-estoque-compras.md:162](04-estoque-compras.md) |  |
| P1 | EST-04 | PCT-09 | M | conf. | Estorno direto, pela tela de Movimentações, de saídas que pertencem a outro documento | [04-estoque-compras.md:176](04-estoque-compras.md) | INT-19 |
| P1 | EST-05 | PCT-09 | P | conf. | Entrada manual aceita custo zero e dilui o custo médio | [04-estoque-compras.md:191](04-estoque-compras.md) |  |
| P1 | EST-06 | PCT-24 | M | conf. | "Controla lote" não tem campo no cadastro e não vale na entrada manual | [04-estoque-compras.md:206](04-estoque-compras.md) |  |
| P1 | EST-07 | PCT-24 | G | conf. | Centro de custo, máquina e talhão da saída são descartados; responsável é lista fictícia | [04-estoque-compras.md:221](04-estoque-compras.md) |  |
| P1 | EST-08 | PCT-24 | M | conf. | Lista de Insumos: abas e filtros não filtram; serviço cadastrado desaparece | [04-estoque-compras.md:238](04-estoque-compras.md) |  |
| P1 | EST-09 | PCT-24 | M | conf. | Não existe tela de lotes e vencimentos | [04-estoque-compras.md:259](04-estoque-compras.md) |  |
| P1 | EST-10 | PCT-24 | G | conf. | Inventário: ajuste sem aprovação nem motivo, e saldo do sistema apurado só na finalização | [04-estoque-compras.md:275](04-estoque-compras.md) |  |
| P1 | EST-11 | PCT-24 | G | conf. | Reposição pelo estoque: repõe só até o mínimo, compara saldo errado e o botão fica preso | [04-estoque-compras.md:295](04-estoque-compras.md) |  |
| P1 | EST-12 | PCT-04 | G | suspeita | Isolamento por fazenda e leitura por módulo existem só na tela | [04-estoque-compras.md:315](04-estoque-compras.md) |  |
| P1 | FIN-03 | PCT-08 | P | conf. | Fechamento de período trava o título pelo vencimento | [05-vendas-financeiro-relatorios.md:334](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-04 | PCT-17 | G | conf. | Não existe baixa parcial | [05-vendas-financeiro-relatorios.md:348](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-05 | PCT-08 | M | conf. | Compensar adiantamento reescreve o valor do título | [05-vendas-financeiro-relatorios.md:364](05-vendas-financeiro-relatorios.md) | INT-03 |
| P1 | FIN-06 | PCT-17 | M | conf. | A conciliação só casa o extrato com título em aberto | [05-vendas-financeiro-relatorios.md:378](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-07 | PCT-04 | M | conf. | A alçada do contas a pagar é pulada por vários caminhos | [05-vendas-financeiro-relatorios.md:393](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-08 | PCT-16 | M | conf. | Títulos vindos de outros módulos chegam sem categoria, emissão e documento | [05-vendas-financeiro-relatorios.md:407](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-09 | PCT-17 | M | conf. | Título de origem pode ser editado ou apagado no Financeiro sem a origem saber | [05-vendas-financeiro-relatorios.md:434](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-10 | PCT-14 | G | conf. | Custo por lote divide pelas cabeças de hoje e não existe custo por arroba produzida | [05-vendas-financeiro-relatorios.md:448](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-11 | PCT-27 | G | conf. | Crédito rural só com parcelas mensais, sem carência, garantias, edição ou cancelamento | [05-vendas-financeiro-relatorios.md:462](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-12 | PCT-27 | M | conf. | O LCDPR é uma cópia que não acompanha estorno, sem número de documento, e nunca foi validado | [05-vendas-financeiro-relatorios.md:479](05-vendas-financeiro-relatorios.md) |  |
| P1 | FIN-13 | PCT-04 | M | conf. | Qualquer usuário do tenant lê títulos, saldos bancários e notas; relatórios e painel sem guarda | [05-vendas-financeiro-relatorios.md:494](05-vendas-financeiro-relatorios.md) |  |
| P1 | REL-01 | PCT-12 | P | conf. | Metade do catálogo de relatórios abre algo diferente do que o título promete | [05-vendas-financeiro-relatorios.md:587](05-vendas-financeiro-relatorios.md) |  |
| P1 | REL-02 | PCT-16 | G | conf. | DRE gerencial com período fixo, "receita bruta" que é líquida e sem custo do gado vendido | [05-vendas-financeiro-relatorios.md:619](05-vendas-financeiro-relatorios.md) |  |
| P1 | REL-03 | PCT-12 | M | conf. | Painel executivo com indicadores errados | [05-vendas-financeiro-relatorios.md:638](05-vendas-financeiro-relatorios.md) | INT-06 |
| P1 | VEN-01 | PCT-26 | M | conf. | Contrato de gado nunca registra entrega | [05-vendas-financeiro-relatorios.md:116](05-vendas-financeiro-relatorios.md) |  |
| P1 | VEN-02 | PCT-04 | P | suspeita | Registrar e cancelar nota dependem da permissão do Financeiro, e falham em silêncio | [05-vendas-financeiro-relatorios.md:131](05-vendas-financeiro-relatorios.md) |  |
| P1 | VEN-03 | PCT-26 | M | conf. | Pedido vira "entregue" por um clique, sem nota, e o painel chama pedido de faturamento | [05-vendas-financeiro-relatorios.md:145](05-vendas-financeiro-relatorios.md) |  |
| P1 | VEN-04 | PCT-26 | M | conf. | Contrato a termo sem os campos que definem a obrigação | [05-vendas-financeiro-relatorios.md:159](05-vendas-financeiro-relatorios.md) |  |
| P1 | FRO-03 | PCT-28 | M | conf. | Depreciação: 5 anos fixos para tudo, sem campo na tela, sem valor residual e sem fim | [06-frota-mercado.md:137](06-frota-mercado.md) |  |
| P1 | FRO-04 | PCT-11 | P | conf. | Frete de venda feito com caminhão próprio é cobrado dos animais que ficaram no lote | [06-frota-mercado.md:152](06-frota-mercado.md) |  |
| P1 | FRO-05 | PCT-16 | G | conf. | Frete é um lançamento solto: sem vínculo com compra, romaneio, venda ou GTA, e pode contar duas vezes | [06-frota-mercado.md:166](06-frota-mercado.md) |  |
| P1 | FRO-06 | PCT-16 | M | conf. | O que a frota paga à vista não chega ao Financeiro; título nasce sem documento e sem data de emissão | [06-frota-mercado.md:181](06-frota-mercado.md) | INT-10 |
| P1 | FRO-07 | PCT-17 | P | suspeita | Título com baixa parcial pode ser alterado ou apagado pelo documento da frota | [06-frota-mercado.md:196](06-frota-mercado.md) |  |
| P1 | FRO-08 | PCT-28 | M | conf. | Fechamento da bomba não confere sequência de leitura nem saldo físico do tanque | [06-frota-mercado.md:206](06-frota-mercado.md) |  |
| P1 | FRO-09 | PCT-28 | M | conf. | Fila offline joga fora o registro quando o erro não é de rede; abastecimento não tem fila | [06-frota-mercado.md:221](06-frota-mercado.md) |  |
| P1 | FRO-10 | PCT-28 | M | conf. | Apontamento não fecha com o horímetro nem com o custo real da máquina | [06-frota-mercado.md:236](06-frota-mercado.md) |  |
| P1 | MER-01 | PCT-29 | M | suspeita | Cotações vêm de raspagem do widget do CEPEA, sem contrato para revenda em SaaS | [06-frota-mercado.md:461](06-frota-mercado.md) |  |
| P1 | MER-02 | PCT-29 | M | conf. | Só existe o indicador de São Paulo, usado como se fosse o preço da praça do cliente | [06-frota-mercado.md:477](06-frota-mercado.md) |  |
| P1 | MER-03 | PCT-29 | M | conf. | Ponto de equilíbrio compara o custo do rebanho inteiro com a arroba do boi gordo, sem lote e sem despesas de venda | [06-frota-mercado.md:492](06-frota-mercado.md) |  |
| P1 | MER-04 | PCT-26 | G | conf. | Calculadora da B3: hedge vira contrato de venda; faltam vencimento, margem, ajuste e custo | [06-frota-mercado.md:508](06-frota-mercado.md) |  |
| P1 | MER-05 | PCT-29 | M | conf. | Coleta grava "sucesso" sem ter trazido a cotação do dia; dado velho só é avisado depois de 5–6 dias | [06-frota-mercado.md:524](06-frota-mercado.md) |  |
| P1 | MER-06 | PCT-29 | M | conf. | Buraco de 70 dias na série (25/09 a 04/12/2026) e gráficos que escondem a lacuna | [06-frota-mercado.md:541](06-frota-mercado.md) |  |
| P1 | MER-07 | PCT-29 | M | conf. | "Motor histórico": rebanho e caixa sempre vazios por coluna inexistente; lotação e estoque são o valor de hoje repetido  | [06-frota-mercado.md:556](06-frota-mercado.md) |  |
| P1 | ADM-01 | PCT-05 | G | conf. | "Fazendas permitidas" do usuário não restringe nada | [07-admin-saas-onboarding.md:451](07-admin-saas-onboarding.md) |  |
| P1 | ADM-02 | PCT-06 | G | conf. | Alçada de aprovação é decidida no navegador e aprovada por quem não é aprovador | [07-admin-saas-onboarding.md:469](07-admin-saas-onboarding.md) |  |
| P1 | ADM-03 | PCT-07 | M | conf. | A aba Segurança não aplica nenhuma política no app do cliente | [07-admin-saas-onboarding.md:495](07-admin-saas-onboarding.md) |  |
| P1 | ADM-04 | PCT-07 | M | conf. | "Meu Perfil" é simulado | [07-admin-saas-onboarding.md:512](07-admin-saas-onboarding.md) |  |
| P1 | ADM-05 | PCT-07 | M | conf. | Um e-mail só pode pertencer a uma organização; não há segundo administrador nem reenvio de convite | [07-admin-saas-onboarding.md:528](07-admin-saas-onboarding.md) |  |
| P1 | ADM-06 | PCT-08 | M | conf. | Fechamento contábil trava pela data de vencimento, com erro cru e reabertura sem rastro | [07-admin-saas-onboarding.md:542](07-admin-saas-onboarding.md) | FIN-03 |
| P1 | ADM-07 | PCT-07 | P | conf. | Validade do certificado digital é inventada | [07-admin-saas-onboarding.md:560](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-07 | PCT-01 | M | conf. | "Pagar agora" da fatura e cobrança por gateway não funcionam | [07-admin-saas-onboarding.md:217](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-08 | PCT-02 | M | conf. | Add-ons não podem ser comprados nem cancelados pelo cliente | [07-admin-saas-onboarding.md:227](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-09 | PCT-02 | M | conf. | Upgrade e downgrade sem regra: sem confirmação, sem pro rata e sem checar o uso | [07-admin-saas-onboarding.md:241](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-10 | PCT-02 | G | conf. | Não há cancelamento, exportação completa dos dados nem encerramento da conta | [07-admin-saas-onboarding.md:258](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-11 | PCT-03 | P | conf. | O painel do dono do SaaS abre para o administrador de qualquer cliente | [07-admin-saas-onboarding.md:271](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-12 | PCT-03 | M | conf. | Acesso do suporte à conta do cliente sem trilha, sem aviso e sem saída | [07-admin-saas-onboarding.md:284](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-13 | PCT-07 | M | conf. | MFA por aplicativo é obrigatório para o dono da conta no primeiro acesso, sem alternativa e sem recuperação | [07-admin-saas-onboarding.md:300](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-14 | PCT-02 | M | suspeita | O cadastro não coleta os dados de cobrança e deixa pontas soltas | [07-admin-saas-onboarding.md:315](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-15 | PCT-30 | M | conf. | Não existe assistente de implantação: o primeiro dia começa num painel vazio | [07-admin-saas-onboarding.md:337](07-admin-saas-onboarding.md) |  |
| P1 | SAAS-17 | PCT-02 | P | conf. | A campanha de desconto aparece na landing e não é aplicada na cobrança | [07-admin-saas-onboarding.md:369](07-admin-saas-onboarding.md) |  |
| P1 | UX-01 | PCT-05 | P | conf. | Usuário não administrador em "Visão Global" quebra as listagens | [07-admin-saas-onboarding.md:642](07-admin-saas-onboarding.md) |  |
| P1 | UX-02 | PCT-30 | P | conf. | Telas pagas somem do menu quando o plano tem lista de módulos | [07-admin-saas-onboarding.md:652](07-admin-saas-onboarding.md) |  |
| P1 | UX-03 | PCT-30 | G | suspeita | "Funciona sem internet" vale para poucas operações | [07-admin-saas-onboarding.md:662](07-admin-saas-onboarding.md) |  |
| P1 | INT-07 | PCT-15 | G | conf. | Não existe resultado do lote; títulos automáticos nascem sem lote | [08-integracoes-entre-modulos.md:243](08-integracoes-entre-modulos.md) |  |
| P1 | INT-08 | PCT-15 | M | conf. | "Custo por arroba" do painel não é custo por arroba produzida | [08-integracoes-entre-modulos.md:256](08-integracoes-entre-modulos.md) |  |
| P1 | INT-09 | PCT-16 | M | conf. | DRE: compra de gado e de insumo vira despesa do mês; competência cai no dia do lançamento | [08-integracoes-entre-modulos.md:266](08-integracoes-entre-modulos.md) |  |
| P1 | INT-10 | PCT-16 | M | conf. | Abastecimento em posto pago à vista não entra no Financeiro | [08-integracoes-entre-modulos.md:280](08-integracoes-entre-modulos.md) |  |
| P1 | INT-11 | PCT-17 | M | conf. | Venda concluída não tem estorno | [08-integracoes-entre-modulos.md:290](08-integracoes-entre-modulos.md) |  |
| P1 | INT-12 | PCT-08 | M | conf. | Período fechado não bloqueia todos os módulos de origem | [08-integracoes-entre-modulos.md:300](08-integracoes-entre-modulos.md) |  |
| P1 | INT-13 | PCT-16 | M | conf. | Frete da compra pode entrar duas vezes no custo e no contas a pagar | [08-integracoes-entre-modulos.md:314](08-integracoes-entre-modulos.md) |  |
| P1 | INT-14 | PCT-16 | M | conf. | Mão de obra e despesas rateadas não chegam ao custo zootécnico; rateio aceita título que já é custo por outro caminho | [08-integracoes-entre-modulos.md:324](08-integracoes-entre-modulos.md) |  |
| P1 | INT-19 | PCT-09 | P | conf. | Estorno pelo Estoque desfaz a baixa de outro módulo sem desfazer o documento | [08-integracoes-entre-modulos.md:378](08-integracoes-entre-modulos.md) |  |
| P1 | VIVO-01 | PCT-12 | ? | conf. | Conversão alimentar "0,16 : 1 ✓ Excelente" com 1 dia de trato | [09-teste-ao-vivo-ciclo-completo.md:32](09-teste-ao-vivo-ciclo-completo.md) |  |
| P1 | VIVO-03 | PCT-15 | ? | conf. | Títulos automáticos sem lote, centro de custo, parcelamento, emissão e terceiro | [09-teste-ao-vivo-ciclo-completo.md:46](09-teste-ao-vivo-ciclo-completo.md) |  |
| P2 | REB-20 | PCT-31 | P | conf. | A lista de animais abre misturando mortos e vendidos e escondendo quem está em carência | [01-rebanho-lotes-pastos-pesagem.md:420](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-21 | PCT-31 | P | conf. | Nome do animal, fornecedor, nota fiscal e doador são digitados e não são gravados | [01-rebanho-lotes-pastos-pesagem.md:431](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-22 | PCT-31 | P | conf. | Categoria escolhida à mão no cadastro é ignorada pela lista | [01-rebanho-lotes-pastos-pesagem.md:442](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-23 | PCT-31 | P | conf. | Falha ao salvar o animal apaga o rascunho | [01-rebanho-lotes-pastos-pesagem.md:453](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-24 | PCT-31 | M | conf. | Genealogia é texto livre: sem validação e sem vínculo com os animais | [01-rebanho-lotes-pastos-pesagem.md:464](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-25 | PCT-31 | M | conf. | Identificação oficial: não há campo SISBOV/PNIB separado, o chip não confere padrão e não há foto | [01-rebanho-lotes-pastos-pesagem.md:475](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-26 | PCT-31 | P | conf. | Carência de abate é calculada por três regras diferentes | [01-rebanho-lotes-pastos-pesagem.md:486](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-27 | PCT-31 | P | conf. | "Pronto p/ Abate" aparece para bezerro, vaca e touro | [01-rebanho-lotes-pastos-pesagem.md:497](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-28 | PCT-31 | M | conf. | A linha do tempo do animal mostra eventos excluídos e não mostra movimentações, baixa nem entrada | [01-rebanho-lotes-pastos-pesagem.md:508](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-29 | PCT-31 | P | conf. | Associar, Remanejar e Processar lote cortam a lista em 1.000 animais e erram a ocupação | [01-rebanho-lotes-pastos-pesagem.md:519](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-30 | PCT-31 | M | conf. | Data de movimentação não é validada no servidor e o histórico de movimentação pode ser alterado e apagado | [01-rebanho-lotes-pastos-pesagem.md:530](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-31 | PCT-31 | P | conf. | Excluir animal: a RPC não confere a permissão de exclusão | [01-rebanho-lotes-pastos-pesagem.md:541](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-32 | PCT-31 | M | conf. | Restrição do usuário por fazenda só existe no navegador; leitura é liberada para o tenant inteiro | [01-rebanho-lotes-pastos-pesagem.md:552](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-33 | PCT-31 | P | conf. | Adubação bloqueia o pasto por 30 dias por padrão e gera alerta de "adubação vencida" aos 90 dias | [01-rebanho-lotes-pastos-pesagem.md:563](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-34 | PCT-31 | M | conf. | Pesagem não registra condição (jejum), tipo nem o lote do dia; a performance por lote usa o lote atual do animal | [01-rebanho-lotes-pastos-pesagem.md:574](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-35 | PCT-31 | G | conf. | Trabalho de curral: sem apartação, sem manejo combinado e o Manejo Rápido só faz pesagem e vacina | [01-rebanho-lotes-pastos-pesagem.md:585](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-36 | PCT-31 | M | conf. | Lote "Pendente (aguardando NF)" é uma segunda entrada de compra, sem financeiro | [01-rebanho-lotes-pastos-pesagem.md:601](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-37 | PCT-31 | M | conf. | Importação de rebanho: faltam data de entrada, finalidade, castrado, nome, status e pesagens anteriores; não aplica as r | [01-rebanho-lotes-pastos-pesagem.md:612](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-38 | PCT-31 | P | conf. | O aviso do Romaneio diz "Nota Fiscal de Saída emitida com sucesso" | [01-rebanho-lotes-pastos-pesagem.md:623](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-41 | PCT-31 | M | suspeita | Reforma de pasto: baixa de estoque gravada direto, com custo vindo do navegador, e o custo não chega ao pasto | [01-rebanho-lotes-pastos-pesagem.md:656](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-42 | PCT-31 | G | conf. | Faltam os relatórios zootécnicos básicos do rebanho | [01-rebanho-lotes-pastos-pesagem.md:667](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-45 | PCT-31 | G | suspeita | Uso em celular e sem sinal cobre só parte do trabalho de campo | [01-rebanho-lotes-pastos-pesagem.md:707](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REB-46 | PCT-31 | M | suspeita | Integração de balança e leitor não foi validada em aparelho | [01-rebanho-lotes-pastos-pesagem.md:718](01-rebanho-lotes-pastos-pesagem.md) |  |
| P2 | REP-08 | PCT-32 | M | conf. | Parto não promove a categoria da matriz (novilha continua novilha) nem conta partos | [02-sanidade-reproducao-protocolos.md:576](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-09 | PCT-32 | P | conf. | Limite de animais do plano pode impedir o registro de um nascimento | [02-sanidade-reproducao-protocolos.md:590](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-11 | PCT-32 | M | conf. | Só existem dois tipos de cobertura (IATF e Monta); faltam IA convencional e TE/FIV | [02-sanidade-reproducao-protocolos.md:612](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-12 | PCT-32 | G | conf. | Touro e sêmen são texto livre: sem estoque de doses, sem exame andrológico, sem resultado por touro/partida/inseminador | [02-sanidade-reproducao-protocolos.md:626](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-13 | PCT-32 | M | conf. | Prazos reprodutivos cravados no código e diferentes entre telas e servidor | [02-sanidade-reproducao-protocolos.md:641](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-14 | PCT-32 | P | conf. | Lançar reprodução com "todas as fazendas" grava evento e protocolo sem fazenda | [02-sanidade-reproducao-protocolos.md:657](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-15 | PCT-32 | M | conf. | Protocolo em andamento não aceita correção: sem desfazer etapa, sem incluir/retirar matriz, cancelamento sem motivo | [02-sanidade-reproducao-protocolos.md:668](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-16 | PCT-32 | M | conf. | Coerência do parto não é validada no servidor | [02-sanidade-reproducao-protocolos.md:682](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-17 | PCT-32 | M | conf. | Alertas reprodutivos são só leitura e ignoram a estação de monta | [02-sanidade-reproducao-protocolos.md:697](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-19 | PCT-32 | G | conf. | Tela de Reprodução carrega todo o histórico e calcula no navegador | [02-sanidade-reproducao-protocolos.md:719](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-20 | PCT-32 | M | conf. | Prenhez atribuída à última cobertura: IATF e repasse se misturam; "taxa de concepção" dos protocolos usa diagnosticadas | [02-sanidade-reproducao-protocolos.md:730](02-sanidade-reproducao-protocolos.md) |  |
| P2 | REP-23 | PCT-32 | M | conf. | Ficha do animal não tem a vida reprodutiva da matriz nem a progênie do touro | [02-sanidade-reproducao-protocolos.md:763](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-09 | PCT-32 | M | conf. | Carência × embarque: referência é "hoje" (UTC), não a data do embarque; animal já em romaneio pode ser tratado | [02-sanidade-reproducao-protocolos.md:236](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-10 | PCT-32 | M | conf. | Carência editada depois de realizado: baixar não vale, subir vale, e a ficha do animal lê outra coluna | [02-sanidade-reproducao-protocolos.md:251](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-11 | PCT-32 | P | conf. | Tipos de manejo sem domínio único (filtros perdem registros) | [02-sanidade-reproducao-protocolos.md:265](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-12 | PCT-32 | M | conf. | Responsável técnico e receituário: campo só existe em "cirurgia" e nunca é exigido | [02-sanidade-reproducao-protocolos.md:280](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-13 | PCT-32 | M | conf. | Manejo Rápido em vários animais grava uma linha de sanidade e um movimento de estoque por cabeça | [02-sanidade-reproducao-protocolos.md:295](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-14 | PCT-32 | P | conf. | Com "todas as fazendas" selecionado, os botões de lançar aparecem e a gravação falha | [02-sanidade-reproducao-protocolos.md:310](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-15 | PCT-32 | P | conf. | Fármacos de protocolo reprodutivo aparecem soltos na Sanidade e podem ser confirmados lá (baixa em dobro) | [02-sanidade-reproducao-protocolos.md:321](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-16 | PCT-32 | M | conf. | Indicadores sanitários rasos: cobertura genérica, sem planejado × realizado, sem custo por cabeça e por lote | [02-sanidade-reproducao-protocolos.md:336](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-17 | PCT-32 | M | conf. | Manejo de lote com data retroativa usa a composição do lote de hoje | [02-sanidade-reproducao-protocolos.md:347](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-19 | PCT-32 | M | conf. | Dose em UI/mg/µg não converte para o estoque (falta concentração e apresentação do produto) | [02-sanidade-reproducao-protocolos.md:369](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-21 | PCT-32 | G | conf. | Curral: não há sequência de tronco nem leitura de bastão/brinco eletrônico | [02-sanidade-reproducao-protocolos.md:394](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-23 | PCT-32 | M | conf. | Plano contratado não é conferido no servidor (transversal: vale para Reprodução) | [02-sanidade-reproducao-protocolos.md:421](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-24 | PCT-32 | P | conf. | Manejo realizado com produto estocável e fazenda sem depósito: grava sem baixa e sem avisar | [02-sanidade-reproducao-protocolos.md:432](02-sanidade-reproducao-protocolos.md) |  |
| P2 | SAN-25 | PCT-32 | M | conf. | Custo de serviço (honorário, exame de laboratório) não entra no custo sanitário | [02-sanidade-reproducao-protocolos.md:443](02-sanidade-reproducao-protocolos.md) |  |
| P2 | CONF-04 | PCT-33 | M | conf. | Curral e ciclo são o mesmo registro; peso de entrada é digitado (padrão 420 kg) | [03-nutricao-confinamento-compra-venda-gado.md:238](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CONF-05 | PCT-33 | M | conf. | Fases do ciclo fixas (15 dias / 90%) e sem ligação com a dieta | [03-nutricao-confinamento-compra-venda-gado.md:248](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CONF-06 | PCT-33 | M | conf. | Check-in não é atômico e não registra a saída do pasto | [03-nutricao-confinamento-compra-venda-gado.md:258](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CONF-07 | PCT-33 | P | conf. | Busca, fase e faixas filtram só a página de 12 currais; exportação idem | [03-nutricao-confinamento-compra-venda-gado.md:268](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CONF-08 | PCT-33 | M | conf. | "Histórico" do curral é montado com dados fixos | [03-nutricao-confinamento-compra-venda-gado.md:278](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-03 | PCT-33 | P | conf. | Custo de aquisição rateado igual por cabeça, mesmo com peso individual | [03-nutricao-confinamento-compra-venda-gado.md:322](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-04 | PCT-33 | P | conf. | O servidor aceita parcelas e custo por animal calculados no navegador sem conferir com o valor da compra | [03-nutricao-confinamento-compra-venda-gado.md:332](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-05 | PCT-33 | P | conf. | Status e edição da compra por `UPDATE` direto; `lotes_compra` sem gatilho de auditoria | [03-nutricao-confinamento-compra-venda-gado.md:342](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-06 | PCT-33 | P | conf. | Lista e indicadores de compras ignoram a fazenda selecionada | [03-nutricao-confinamento-compra-venda-gado.md:352](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-07 | PCT-33 | P | conf. | Fim da quarentena depende de alguém com permissão de Sanidade abrir o módulo | [03-nutricao-confinamento-compra-venda-gado.md:362](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-08 | PCT-33 | M | suspeita | Nota de entrada da compra é só um cabeçalho; desconto ignorado; cancelamento mantém a nota; "NF já lançada" não vincula  | [03-nutricao-confinamento-compra-venda-gado.md:372](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-09 | PCT-33 | M | suspeita | Frete e comissão sem parceiro obrigatório, sem vínculo com a Frota e com risco de frete contado duas vezes | [03-nutricao-confinamento-compra-venda-gado.md:382](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-10 | PCT-33 | M | suspeita | Animais entram com brinco provisório e não há fluxo de identificação em massa; importação por planilha desligada | [03-nutricao-confinamento-compra-venda-gado.md:392](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | CPA-11 | PCT-33 | M | conf. | Falta a entrada rápida de lote comprado | [03-nutricao-confinamento-compra-venda-gado.md:402](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | NUT-04 | PCT-33 | M | conf. | Formulação não calcula MS, PB e NDT a partir dos ingredientes; faltam tipos de suplemento a pasto | [03-nutricao-confinamento-compra-venda-gado.md:104](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | NUT-05 | PCT-33 | M | suspeita | Trato rateado igual por cabeça e gravado linha a linha (uma linha por animal × ingrediente) | [03-nutricao-confinamento-compra-venda-gado.md:114](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | NUT-06 | PCT-33 | M | conf. | Um único depósito por trato | [03-nutricao-confinamento-compra-venda-gado.md:124](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | NUT-07 | PCT-33 | M | conf. | Dieta sem versão: editar muda a fórmula em uso e o custo exibido é o do dia do cadastro | [03-nutricao-confinamento-compra-venda-gado.md:134](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | NUT-08 | PCT-33 | P | conf. | Histórico de tratos limitado aos 200 últimos, sem período; exportação só das dietas | [03-nutricao-confinamento-compra-venda-gado.md:144](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | NUT-09 | PCT-33 | M | conf. | Lançamento diário de trato pesado para o campo | [03-nutricao-confinamento-compra-venda-gado.md:154](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | NUT-10 | PCT-33 | M | conf. | Não há custo da diária por cabeça nem custo da @ produzida apurados | [03-nutricao-confinamento-compra-venda-gado.md:164](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | PNL-02 | PCT-33 | P | conf. | Autonomia do silo soma todos os insumos em um único estoque | [03-nutricao-confinamento-compra-venda-gado.md:590](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | PNL-03 | PCT-33 | M | conf. | Faltam mortalidade, peso médio, movimentação do período e filtro por período/categoria | [03-nutricao-confinamento-compra-venda-gado.md:600](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | PNL-04 | PCT-33 | P | conf. | "Estoque" conta animais comprados que ainda não chegaram; lotação assume 1 UA para animal sem peso | [03-nutricao-confinamento-compra-venda-gado.md:610](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-06 | PCT-33 | P | conf. | Carência e datas calculadas com a data em UTC; a regra de carência existe em quatro cópias | [03-nutricao-confinamento-compra-venda-gado.md:476](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-07 | PCT-33 | M | conf. | Funrural/Senar do acerto é digitado à mão, não usa a configuração fiscal, e o título nasce pelo líquido | [03-nutricao-confinamento-compra-venda-gado.md:486](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-08 | PCT-33 | M | conf. | Conta a receber da venda: um título, vencimento fixo em 30 dias, cliente achado pelo nome | [03-nutricao-confinamento-compra-venda-gado.md:496](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-09 | PCT-33 | M | conf. | Venda sem frete e sem vínculo com a Frota | [03-nutricao-confinamento-compra-venda-gado.md:506](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-10 | PCT-33 | M | conf. | Do romaneio não se chega à nota fiscal; o "Gerar NF" não faz nada | [03-nutricao-confinamento-compra-venda-gado.md:516](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-11 | PCT-33 | P | suspeita | A tela exige fazenda selecionada e carrega todos os romaneios sem paginação | [03-nutricao-confinamento-compra-venda-gado.md:526](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-12 | PCT-33 | P | conf. | PDF do romaneio sem a lista de animais e com a marca do sistema no cabeçalho | [03-nutricao-confinamento-compra-venda-gado.md:536](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-13 | PCT-33 | P | conf. | Na venda o preço só pode ser informado por arroba | [03-nutricao-confinamento-compra-venda-gado.md:546](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | ROM-14 | PCT-33 | P | conf. | Colunas sensíveis de `romaneios` alteráveis por `UPDATE` direto; fazenda de destino gravada fora da transação | [03-nutricao-confinamento-compra-venda-gado.md:556](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P2 | COM-04 | PCT-34 | P | conf. | Solicitação editável e excluível depois de aprovada; solicitante é texto livre | [04-estoque-compras.md:661](04-estoque-compras.md) |  |
| P2 | COM-09 | PCT-34 | G | conf. | Não existe devolução de compra; o único "desfazer" é excluir a nota inteira | [04-estoque-compras.md:741](04-estoque-compras.md) |  |
| P2 | COM-10 | PCT-34 | M | conf. | "Análise de preço" sem rota e com colunas inexistentes; o sistema não tem histórico de preço | [04-estoque-compras.md:756](04-estoque-compras.md) |  |
| P2 | COM-12 | PCT-34 | P | conf. | Painel de Compras: botões sem ação, "Saving" calculado errado e gráficos fabricados | [04-estoque-compras.md:788](04-estoque-compras.md) |  |
| P2 | COM-13 | PCT-34 | M | conf. | Fornecedor: avaliação e mapa fictícios; cadastro sem trava de duplicidade nem controle de dados bancários | [04-estoque-compras.md:803](04-estoque-compras.md) |  |
| P2 | COM-14 | PCT-34 | M | conf. | Cotação: condição de pagamento e validade ignoradas; contratação sem justificativa nem registro | [04-estoque-compras.md:820](04-estoque-compras.md) |  |
| P2 | COM-15 | PCT-34 | M | conf. | Pedido: condição, natureza e financeiro decorativos; sem cancelar, sem PDF; pedidos `canceled` invisíveis | [04-estoque-compras.md:836](04-estoque-compras.md) |  |
| P2 | COM-19 | PCT-34 | P | suspeita | Vencimentos das parcelas contados a partir de hoje; prazo do fornecedor não é usado | [04-estoque-compras.md:910](04-estoque-compras.md) |  |
| P2 | COM-20 | PCT-34 | P | conf. | Solicitação: "Empresa / Unidade" e "Safra / Projeto" são decorativos | [04-estoque-compras.md:924](04-estoque-compras.md) |  |
| P2 | COM-21 | PCT-34 | M | conf. | Notas: "DIVERGÊNCIAS", aba "Fiscal", dossiê e natureza da operação são decorativos | [04-estoque-compras.md:939](04-estoque-compras.md) |  |
| P2 | COM-22 | PCT-34 | G | conf. | Lacunas de Compras diante de um ERP agro de mercado | [04-estoque-compras.md:954](04-estoque-compras.md) |  |
| P2 | COM-23 | PCT-34 | P | suspeita | Integridade: nota, pedido e fornecedor duplicáveis por concorrência; nota de gado lançável como insumo | [04-estoque-compras.md:972](04-estoque-compras.md) |  |
| P2 | EST-13 | PCT-34 | M | conf. | Movimentações: filtros, abas, indicador de transferências e exportação | [04-estoque-compras.md:330](04-estoque-compras.md) |  |
| P2 | EST-14 | PCT-34 | M | conf. | Cadastro do produto sem os campos de farmácia e de reposição; subcategoria é descartada | [04-estoque-compras.md:354](04-estoque-compras.md) |  |
| P2 | EST-15 | PCT-34 | M | conf. | Unidade de compra × unidade de consumo só funciona na nota e no pedido | [04-estoque-compras.md:369](04-estoque-compras.md) |  |
| P2 | EST-16 | PCT-34 | M | conf. | Motivo da movimentação é texto solto e o padrão da saída é "Ajuste de Estoque" | [04-estoque-compras.md:385](04-estoque-compras.md) |  |
| P2 | EST-17 | PCT-34 | G | conf. | Transferência entre fazendas não existe na tela e não há mercadoria em trânsito | [04-estoque-compras.md:400](04-estoque-compras.md) |  |
| P2 | EST-18 | PCT-34 | M | conf. | Entrada com data retroativa é aceita sem aviso; período fechado depende só do financeiro | [04-estoque-compras.md:415](04-estoque-compras.md) |  |
| P2 | EST-19 | PCT-34 | M | conf. | Parâmetros do estoque não têm tela | [04-estoque-compras.md:430](04-estoque-compras.md) |  |
| P2 | EST-20 | PCT-34 | M | conf. | Painel do estoque: cada bloco usa um escopo diferente | [04-estoque-compras.md:443](04-estoque-compras.md) |  |
| P2 | EST-21 | PCT-34 | M | conf. | Inventário: folha de contagem, lote novo, desempenho e proteção do concluído | [04-estoque-compras.md:458](04-estoque-compras.md) |  |
| P2 | EST-22 | PCT-34 | M | conf. | Perdas e quebras não têm relatório, aprovação nem reflexo no resultado | [04-estoque-compras.md:474](04-estoque-compras.md) |  |
| P2 | EST-23 | PCT-34 | M | conf. | Falta a ficha do item com saldo acumulado e a posição de estoque em uma data | [04-estoque-compras.md:489](04-estoque-compras.md) |  |
| P2 | EST-24 | PCT-34 | M | conf. | Depósito: detalhes sem lote, página sem acesso e troca de fazenda | [04-estoque-compras.md:503](04-estoque-compras.md) |  |
| P2 | EST-25 | PCT-34 | G | conf. | Uso no campo: sem requisição de materiais, sem código de barras, sem modo offline | [04-estoque-compras.md:522](04-estoque-compras.md) |  |
| P2 | EST-26 | PCT-34 | M | suspeita | Limite de plano vale só no menu | [04-estoque-compras.md:537](04-estoque-compras.md) |  |
| P2 | EST-27 | PCT-34 | P | conf. | Rascunho na nuvem: chave única global entre todos os usuários da plataforma | [04-estoque-compras.md:549](04-estoque-compras.md) |  |
| P2 | EST-29 | PCT-34 | G | conf. | Lacunas do Estoque diante de um ERP agro de mercado | [04-estoque-compras.md:580](04-estoque-compras.md) |  |
| P2 | FIN-14 | PCT-35 | M | conf. | Rateio entre lotes só por percentual digitado | [05-vendas-financeiro-relatorios.md:510](05-vendas-financeiro-relatorios.md) |  |
| P2 | FIN-15 | PCT-35 | M | conf. | Centro de custo é uma lista fixa de cinco textos | [05-vendas-financeiro-relatorios.md:525](05-vendas-financeiro-relatorios.md) |  |
| P2 | FIN-16 | PCT-35 | P | conf. | Estorno de baixa e de transferência sempre com a data de hoje | [05-vendas-financeiro-relatorios.md:539](05-vendas-financeiro-relatorios.md) |  |
| P2 | FIN-17 | PCT-35 | M | suspeita | Indicadores somados no navegador podem truncar sem aviso | [05-vendas-financeiro-relatorios.md:549](05-vendas-financeiro-relatorios.md) |  |
| P2 | FIN-18 | PCT-35 | G | conf. | Sem cobrança nem pagamento eletrônico e sem saída para a contabilidade | [05-vendas-financeiro-relatorios.md:559](05-vendas-financeiro-relatorios.md) |  |
| P2 | REL-04 | PCT-35 | M | conf. | Período, agendamento, dossiê e filtros do catálogo são decorativos | [05-vendas-financeiro-relatorios.md:665](05-vendas-financeiro-relatorios.md) |  |
| P2 | REL-05 | PCT-35 | G | conf. | Relatórios que o escritório de fazenda usa e não existem | [05-vendas-financeiro-relatorios.md:679](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-05 | PCT-35 | P | conf. | Contrato "a fixar" fica com valor zero para sempre | [05-vendas-financeiro-relatorios.md:173](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-06 | PCT-35 | M | conf. | Hedge mede o resultado contra o preço à vista e ignora contrato, ajuste e base | [05-vendas-financeiro-relatorios.md:186](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-07 | PCT-35 | P | conf. | "Excluir nota" é um caminho paralelo ao cancelamento, sem transação | [05-vendas-financeiro-relatorios.md:201](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-08 | PCT-35 | M | conf. | Cadastro de cliente não diferencia frigorífico, leiloeira e produtor | [05-vendas-financeiro-relatorios.md:211](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-09 | PCT-35 | M | conf. | Comissão, frete e Funrural da nota de produtos não chegam ao Financeiro | [05-vendas-financeiro-relatorios.md:224](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-10 | PCT-35 | P | conf. | Dois fluxos de aprovação de contrato ao mesmo tempo | [05-vendas-financeiro-relatorios.md:237](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-11 | PCT-35 | P | conf. | Excluir contrato apaga fixações e hedge e solta as notas | [05-vendas-financeiro-relatorios.md:247](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-12 | PCT-35 | M | conf. | A nota interna não guarda os dados do documento fiscal emitido fora | [05-vendas-financeiro-relatorios.md:260](05-vendas-financeiro-relatorios.md) |  |
| P2 | VEN-13 | PCT-35 | M | conf. | Não existe devolução de venda | [05-vendas-financeiro-relatorios.md:274](05-vendas-financeiro-relatorios.md) |  |
| P2 | FRO-11 | PCT-36 | M | conf. | Abastecimento soma qualquer produto em litros, não confere o combustível da máquina e só valida o tanque no navegador | [06-frota-mercado.md:250](06-frota-mercado.md) |  |
| P2 | FRO-12 | PCT-36 | M | conf. | Medidor: não há troca de horímetro, o checklist não atualiza a leitura e o implemento nunca acumula horas | [06-frota-mercado.md:264](06-frota-mercado.md) |  |
| P2 | FRO-13 | PCT-36 | P | conf. | Quadro de manutenção da tela de Máquinas conclui e reabre OS só arrastando o cartão | [06-frota-mercado.md:278](06-frota-mercado.md) |  |
| P2 | FRO-14 | PCT-36 | M | conf. | Checklist reprovado: a OS automática não recebe a falha nova, ignora OS aguardando peça e a máquina continua "Operaciona | [06-frota-mercado.md:288](06-frota-mercado.md) |  |
| P2 | FRO-15 | PCT-36 | M | conf. | OS: mão de obra em um campo só, parada em dias e um único título por fornecedor | [06-frota-mercado.md:302](06-frota-mercado.md) |  |
| P2 | FRO-16 | PCT-36 | M | conf. | Custo por hora não inclui operador, seguro/licenciamento, pneus, aluguel nem juros do capital | [06-frota-mercado.md:317](06-frota-mercado.md) |  |
| P2 | FRO-17 | PCT-36 | G | conf. | Pneus: sem histórico de posição, recapagem é só um status e não há custo por km/hora | [06-frota-mercado.md:331](06-frota-mercado.md) |  |
| P2 | FRO-18 | PCT-36 | M | conf. | Documentos: sem anexo, sem renovação assistida, valor não vai ao Financeiro e CNH vencida só avisa | [06-frota-mercado.md:345](06-frota-mercado.md) |  |
| P2 | FRO-19 | PCT-36 | M | conf. | Indicadores calculados sobre a página carregada e sem período; MTBF inflado; exportações parciais | [06-frota-mercado.md:360](06-frota-mercado.md) |  |
| P2 | FRO-20 | PCT-36 | P | conf. | Multi-fazenda: na Visão Global o abastecimento não salva e não avisa; máquina de outra fazenda não aparece na bomba | [06-frota-mercado.md:374](06-frota-mercado.md) |  |
| P2 | FRO-21 | PCT-36 | G | conf. | Operador no celular: abastecer e apontar exigem formulário de escritório | [06-frota-mercado.md:384](06-frota-mercado.md) |  |
| P2 | FRO-22 | PCT-36 | M | conf. | Tipo de máquina é texto livre, mas várias regras dependem do nome exato | [06-frota-mercado.md:399](06-frota-mercado.md) |  |
| P2 | FRO-24 | PCT-36 | M | conf. | SaaS: sem limite por plano, RPC de indicadores sem checagem de permissão e fretes mexendo no Financeiro só com permissão | [06-frota-mercado.md:431](06-frota-mercado.md) |  |
| P2 | FRO-25 | PCT-36 | P | conf. | Lacunas frente a um ERP agro atual (em ordem de valor para a venda) | [06-frota-mercado.md:441](06-frota-mercado.md) |  |
| P2 | MER-08 | PCT-36 | M | conf. | Faltam indicadores e relações de troca que o pecuarista usa | [06-frota-mercado.md:571](06-frota-mercado.md) |  |
| P2 | MER-09 | PCT-36 | M | conf. | "Sazonalidade" é só sobreposição de anos em valor nominal | [06-frota-mercado.md:585](06-frota-mercado.md) |  |
| P2 | MER-10 | PCT-36 | M | suspeita | Alertas de preço: só navegador, 20 por empresa, sem alerta de margem e push sem prova em produção | [06-frota-mercado.md:599](06-frota-mercado.md) |  |
| P2 | MER-11 | PCT-36 | M | conf. | Ofertas: "melhor oferta" ignora prazo e praça, não há edição nem ligação com parceiros e Vendas | [06-frota-mercado.md:615](06-frota-mercado.md) |  |
| P2 | MER-12 | PCT-36 | P | suspeita | "Custo por dia" sugerido no simulador pode sair subestimado | [06-frota-mercado.md:631](06-frota-mercado.md) |  |
| P2 | MER-13 | PCT-36 | M | suspeita | Mercado não alimenta a projeção de venda do lote nem a marcação dos contratos a fixar | [06-frota-mercado.md:641](06-frota-mercado.md) |  |
| P2 | ADM-08 | PCT-37 | M | conf. | A auditoria não cobre os atos administrativos e aceita linha forjada | [07-admin-saas-onboarding.md:570](07-admin-saas-onboarding.md) |  |
| P2 | ADM-09 | PCT-37 | P | conf. | Excluir empresa ou fazenda engole o erro e pode apagar contas bancárias e depósitos em cascata | [07-admin-saas-onboarding.md:580](07-admin-saas-onboarding.md) |  |
| P2 | ADM-10 | PCT-37 | P | conf. | Em "Visão Global", salvar usuário ou perfil não faz nada | [07-admin-saas-onboarding.md:590](07-admin-saas-onboarding.md) |  |
| P2 | ADM-11 | PCT-37 | P | conf. | A matriz de permissões trata "Administração" como um bloco e `approve` só vale em Compras | [07-admin-saas-onboarding.md:600](07-admin-saas-onboarding.md) |  |
| P2 | ADM-12 | PCT-37 | P | conf. | Intelligence Hub da Administração: checklist lê o campo errado e o "score" é inventado | [07-admin-saas-onboarding.md:610](07-admin-saas-onboarding.md) |  |
| P2 | ADM-13 | PCT-37 | M | conf. | LGPD: só o cadastro de parceiros está coberto | [07-admin-saas-onboarding.md:620](07-admin-saas-onboarding.md) |  |
| P2 | SAAS-16 | PCT-37 | M | conf. | Os módulos do plano só valem na tela; o servidor não confere | [07-admin-saas-onboarding.md:359](07-admin-saas-onboarding.md) |  |
| P2 | SAAS-18 | PCT-37 | P | conf. | O recibo da assinatura não serve como comprovante | [07-admin-saas-onboarding.md:379](07-admin-saas-onboarding.md) |  |
| P2 | SAAS-19 | PCT-37 | P | conf. | As chaves de gateway da tela não são usadas e o "teste" finge sucesso | [07-admin-saas-onboarding.md:389](07-admin-saas-onboarding.md) |  |
| P2 | SAAS-20 | PCT-37 | M | conf. | Painel do dono do SaaS mostra infraestrutura e indicadores inventados | [07-admin-saas-onboarding.md:399](07-admin-saas-onboarding.md) |  |
| P2 | SAAS-21 | PCT-37 | M | conf. | Tenant de demonstração: opções sem efeito e sem usuário de demonstração | [07-admin-saas-onboarding.md:409](07-admin-saas-onboarding.md) |  |
| P2 | SAAS-22 | PCT-37 | P | conf. | Tela "Assinatura & Planos" afirma coisas fixas e erradas | [07-admin-saas-onboarding.md:419](07-admin-saas-onboarding.md) |  |
| P2 | SAAS-23 | PCT-37 | M | conf. | Nenhuma comunicação de ciclo de vida é enviada | [07-admin-saas-onboarding.md:429](07-admin-saas-onboarding.md) |  |
| P2 | UX-04 | PCT-37 | M | conf. | A "busca global" só navega pelo menu | [07-admin-saas-onboarding.md:672](07-admin-saas-onboarding.md) |  |
| P2 | UX-05 | PCT-37 | P | conf. | Atalhos de teclado tomam Ctrl+P, Ctrl+F, Ctrl+N e Ctrl+T | [07-admin-saas-onboarding.md:682](07-admin-saas-onboarding.md) |  |
| P2 | UX-06 | PCT-37 | M | conf. | Edição simultânea não tem proteção | [07-admin-saas-onboarding.md:692](07-admin-saas-onboarding.md) |  |
| P2 | UX-07 | PCT-37 | P | conf. | A fazenda ativa não é lembrada e o seletor mistura conceitos | [07-admin-saas-onboarding.md:702](07-admin-saas-onboarding.md) |  |
| P2 | UX-08 | PCT-37 | M | conf. | Mensagens de erro técnicas chegam ao usuário | [07-admin-saas-onboarding.md:712](07-admin-saas-onboarding.md) |  |
| P2 | UX-09 | PCT-37 | M | conf. | Ajuda e suporte: só um link de e-mail | [07-admin-saas-onboarding.md:722](07-admin-saas-onboarding.md) |  |
| P2 | UX-10 | PCT-37 | M | suspeita | Uso em celular de 380 px nas telas de administração e assinatura | [07-admin-saas-onboarding.md:732](07-admin-saas-onboarding.md) |  |
| P2 | UX-11 | PCT-37 | G | conf. | Integrações e API: não há porta de entrada para terceiros | [07-admin-saas-onboarding.md:742](07-admin-saas-onboarding.md) |  |
| P2 | INT-15 | PCT-38 | P | conf. | Saída manual de estoque apropriada ao lote usa as cabeças de hoje e ignora estorno | [08-integracoes-entre-modulos.md:338](08-integracoes-entre-modulos.md) |  |
| P2 | INT-16 | PCT-38 | P | conf. | Morte no transporte da compra não corrige os números do lote | [08-integracoes-entre-modulos.md:348](08-integracoes-entre-modulos.md) |  |
| P2 | INT-17 | PCT-38 | P | conf. | Custo de sanidade usa custo médio diferente do que o estoque baixou | [08-integracoes-entre-modulos.md:358](08-integracoes-entre-modulos.md) |  |
| P2 | INT-18 | PCT-38 | M | conf. | Datas em UTC: depois das 21h o servidor já está no dia seguinte | [08-integracoes-entre-modulos.md:368](08-integracoes-entre-modulos.md) |  |
| P2 | INT-20 | PCT-38 | M | conf. | Operações sem idempotência no servidor | [08-integracoes-entre-modulos.md:388](08-integracoes-entre-modulos.md) |  |
| P2 | INT-21 | PCT-38 | M | conf. | "Rebanho" tem cinco definições | [08-integracoes-entre-modulos.md:398](08-integracoes-entre-modulos.md) |  |
| P2 | INT-22 | PCT-38 | M | conf. | Faturamento de Vendas, receita do Financeiro e valor dos romaneios não batem | [08-integracoes-entre-modulos.md:408](08-integracoes-entre-modulos.md) |  |
| P2 | INT-23 | PCT-38 | P | conf. | Indicador de fluxo de caixa lê títulos; livro caixa lê movimentos | [08-integracoes-entre-modulos.md:418](08-integracoes-entre-modulos.md) |  |
| P2 | INT-24 | PCT-38 | M | conf. | Fechamento do rebanho grava a foto do dia do clique | [08-integracoes-entre-modulos.md:428](08-integracoes-entre-modulos.md) |  |
| P2 | INT-25 | PCT-38 | P | conf. | Transferência sem fazenda de destino é gravada como abate | [08-integracoes-entre-modulos.md:438](08-integracoes-entre-modulos.md) |  |
| P2 | INT-26 | PCT-38 | P | conf. | Custo de serviço do manejo e da reprodução fora do custo do animal | [08-integracoes-entre-modulos.md:448](08-integracoes-entre-modulos.md) |  |
| P2 | INT-27 | PCT-38 | G | conf. | Custo de pasto não chega ao animal | [08-integracoes-entre-modulos.md:458](08-integracoes-entre-modulos.md) |  |
| P2 | INT-28 | PCT-38 | M | conf. | Projeção de venda usa preço digitado; ponto de equilíbrio não recorta por lote | [08-integracoes-entre-modulos.md:468](08-integracoes-entre-modulos.md) |  |
| P2 | INT-29 | PCT-38 | M | conf. | O repositório não reconstrói o banco | [08-integracoes-entre-modulos.md:478](08-integracoes-entre-modulos.md) |  |
| P2 | VIVO-02 | PCT-18 | ? | conf. | Chegada mais pesada que a origem (−7,78% de quebra) aceita sem alerta | [09-teste-ao-vivo-ciclo-completo.md:39](09-teste-ao-vivo-ciclo-completo.md) |  |
| P2 | VIVO-04 | PCT-10 | ? | conf. | Editar a data do manejo não move a data de aplicação nem o reforço | [09-teste-ao-vivo-ciclo-completo.md:53](09-teste-ao-vivo-ciclo-completo.md) |  |
| P2 | VIVO-05 | PCT-21 | ? | conf. | Validade do frasco não é herdada do lote do estoque | [09-teste-ao-vivo-ciclo-completo.md:59](09-teste-ao-vivo-ciclo-completo.md) |  |
| P2 | VIVO-06 | PCT-23 | ? | conf. | "Salvar dieta" falha em silêncio quando há linha de ingrediente vazia | [09-teste-ao-vivo-ciclo-completo.md:64](09-teste-ao-vivo-ciclo-completo.md) |  |
| P2 | VIVO-07 | PCT-18 | ? | conf. | Carência de abate bloqueia também a venda de animal vivo | [09-teste-ao-vivo-ciclo-completo.md:69](09-teste-ao-vivo-ciclo-completo.md) |  |
| P2 | VIVO-09 | PCT-18 | ? | conf. | Base do Funrural no acerto inclui bonificação e não abate descontos | [09-teste-ao-vivo-ciclo-completo.md:80](09-teste-ao-vivo-ciclo-completo.md) |  |
| P2 | VIVO-10 | PCT-15 | ? | conf. | Lote vendido inteiro continua ATIVO e sem resultado | [09-teste-ao-vivo-ciclo-completo.md:85](09-teste-ao-vivo-ciclo-completo.md) |  |
| P3 | REB-39 | PCT-31 | M | conf. | Busca, ordenação e filtros da lista de animais | [01-rebanho-lotes-pastos-pesagem.md:634](01-rebanho-lotes-pastos-pesagem.md) |  |
| P3 | REB-40 | PCT-31 | P | conf. | Acertos do cadastro: peso sem faixa, idade digitada não marca nascimento estimado, datas em UTC | [01-rebanho-lotes-pastos-pesagem.md:645](01-rebanho-lotes-pastos-pesagem.md) |  |
| P3 | REB-43 | PCT-31 | P | conf. | Aviso de limite do plano no navegador compara o rebanho da fazenda ativa com o limite do tenant | [01-rebanho-lotes-pastos-pesagem.md:678](01-rebanho-lotes-pastos-pesagem.md) |  |
| P3 | REB-44 | PCT-31 | P | conf. | Acabamento do dossiê, dos cards e dos modais | [01-rebanho-lotes-pastos-pesagem.md:689](01-rebanho-lotes-pastos-pesagem.md) |  |
| P3 | REP-18 | PCT-32 | P | conf. | Parâmetros de aptidão à cobertura não cobrem a monta natural nem a etapa de IA do protocolo | [02-sanidade-reproducao-protocolos.md:708](02-sanidade-reproducao-protocolos.md) |  |
| P3 | REP-21 | PCT-32 | P | conf. | Modelos de sistema: protocolos de rebanho leiteiro, "J-Synch" com etapas que não correspondem ao protocolo, e sobras de  | [02-sanidade-reproducao-protocolos.md:741](02-sanidade-reproducao-protocolos.md) |  |
| P3 | REP-22 | PCT-32 | M | conf. | Lançamento em lote: teto de 500 sem divisão, sem leitura de brinco, sem ECC | [02-sanidade-reproducao-protocolos.md:752](02-sanidade-reproducao-protocolos.md) |  |
| P3 | SAN-18 | PCT-32 | P | conf. | Reforço e "data de revisão" não fecham o ciclo | [02-sanidade-reproducao-protocolos.md:358](02-sanidade-reproducao-protocolos.md) |  |
| P3 | SAN-20 | PCT-32 | P | conf. | Acabamento da lista de sanidade | [02-sanidade-reproducao-protocolos.md:383](02-sanidade-reproducao-protocolos.md) |  |
| P3 | SAN-22 | PCT-32 | P | conf. | "Hoje" do servidor é UTC em parte das regras de sanidade | [02-sanidade-reproducao-protocolos.md:410](02-sanidade-reproducao-protocolos.md) |  |
| P3 | CONF-09 | PCT-33 | P | conf. | KPI "GMD do Rebanho" na tela de confinamento não é dos animais confinados | [03-nutricao-confinamento-compra-venda-gado.md:288](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P3 | CPA-12 | PCT-33 | P | conf. | Código morto e "Troca de gado" sem registro da contrapartida | [03-nutricao-confinamento-compra-venda-gado.md:412](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P3 | NUT-11 | PCT-33 | P | conf. | Atalho "Ir para Estoque" aponta para rota que não existe | [03-nutricao-confinamento-compra-venda-gado.md:174](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P3 | NUT-12 | PCT-33 | P | conf. | Erro do relatório de dietas é engolido e vira "Nenhuma dieta formulada" | [03-nutricao-confinamento-compra-venda-gado.md:184](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P3 | NUT-13 | PCT-33 | P | conf. | Simulador com preço padrão de R$ 240/@ e sem cenário de suplementação | [03-nutricao-confinamento-compra-venda-gado.md:194](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P3 | PNL-05 | PCT-33 | P | suspeita | O painel decide os módulos do plano por regra própria | [03-nutricao-confinamento-compra-venda-gado.md:620](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P3 | PNL-06 | PCT-33 | P | conf. | Linguagem distante do pecuarista | [03-nutricao-confinamento-compra-venda-gado.md:630](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P3 | ROM-15 | PCT-33 | P | conf. | Limite de quebra fixo em 4% e peso de chegada não vira pesagem | [03-nutricao-confinamento-compra-venda-gado.md:566](03-nutricao-confinamento-compra-venda-gado.md) |  |
| P3 | COM-24 | PCT-34 | P | conf. | Acabamento de Compras | [04-estoque-compras.md:985](04-estoque-compras.md) |  |
| P3 | EST-28 | PCT-34 | M | conf. | Acabamento do Estoque | [04-estoque-compras.md:563](04-estoque-compras.md) |  |
| P3 | FIN-19 | PCT-35 | P | conf. | Acabamentos do Financeiro | [05-vendas-financeiro-relatorios.md:574](05-vendas-financeiro-relatorios.md) |  |
| P3 | REL-06 | PCT-35 | P | conf. | Exportação do visualizador usa o tenant do perfil e chama CSV de Excel | [05-vendas-financeiro-relatorios.md:698](05-vendas-financeiro-relatorios.md) |  |
| P3 | VEN-14 | PCT-35 | P | conf. | Remoções sem confirmação e erro cru no painel de execução do contrato | [05-vendas-financeiro-relatorios.md:284](05-vendas-financeiro-relatorios.md) |  |
| P3 | VEN-15 | PCT-35 | P | conf. | Indicadores enfeitados no painel de vendas | [05-vendas-financeiro-relatorios.md:294](05-vendas-financeiro-relatorios.md) |  |
| P3 | FRO-23 | PCT-36 | P | conf. | Itens decorativos e acabamento | [06-frota-mercado.md:413](06-frota-mercado.md) |  |
| P3 | MER-14 | PCT-36 | P | conf. | Acabamento das telas do Mercado | [06-frota-mercado.md:654](06-frota-mercado.md) |  |
| P3 | MER-15 | PCT-36 | P | conf. | SaaS: cotações legíveis por qualquer usuário autenticado, independentemente do plano | [06-frota-mercado.md:669](06-frota-mercado.md) |  |
| P3 | ADM-14 | PCT-37 | P | conf. | Acabamentos: gráficos inventados nas Aprovações e tela de teste do Sentry exposta | [07-admin-saas-onboarding.md:630](07-admin-saas-onboarding.md) |  |
| P3 | SAAS-24 | PCT-37 | P | conf. | Nomes comerciais e de marca inconsistentes | [07-admin-saas-onboarding.md:439](07-admin-saas-onboarding.md) |  |
| P3 | UX-12 | PCT-37 | G | conf. | Idioma, moeda e unidades | [07-admin-saas-onboarding.md:752](07-admin-saas-onboarding.md) |  |
| P3 | INT-30 | PCT-38 | P | conf. | Acabamento | [08-integracoes-entre-modulos.md:488](08-integracoes-entre-modulos.md) |  |
| P3 | VIVO-08 | PCT-18 | ? | conf. | Animais escolhidos como Transferência continuam selecionados ao trocar para Abate | [09-teste-ao-vivo-ciclo-completo.md:75](09-teste-ao-vivo-ciclo-completo.md) |  |
| P3 | VIVO-11 | PCT-18 | ? | conf. | Fornecedor cadastrado pelo atalho da compra fica sem documento | [09-teste-ao-vivo-ciclo-completo.md:90](09-teste-ao-vivo-ciclo-completo.md) |  |
