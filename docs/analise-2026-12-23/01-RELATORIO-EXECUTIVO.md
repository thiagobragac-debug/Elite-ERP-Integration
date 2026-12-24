# Tauze ERP — análise completa (23/12/2026)

Visão de zootecnista, médico-veterinário e gestor de fazenda, feita do zero, a partir do código, do banco em uso e de testes ao vivo numa conta nova. Relatórios e testes anteriores não foram consultados.

## Conclusão

O núcleo é bom e está acima do que se vê em sistemas de fazenda do mesmo porte: pesagem → GMD, manejo → estoque → custo → carência, e embarque → acerto do abate → contas a receber → DRE funcionaram de ponta a ponta com números corretos e travas inteligentes.

**Eu não venderia hoje sem antes corrigir 9 pontos.** Eles não são de aparência: três mexem com dinheiro ou estoque do cliente, um com obrigação fiscal, um com a sua receita, um com sanidade, dois com custo de máquina e dois com LGPD. O restante é evolução.

| Gravidade                                        | Quantidade                     |
| ------------------------------------------------ | ------------------------------ |
| P0 — corrigir antes de vender                    | 9                              |
| P1 — regra errada ou lacuna que compromete o uso | 68                             |
| P2/P3 — melhoria e acabamento                    | mais de 130, nos levantamentos |

## Os 9 P0

| ID      | Problema                                                                                 | Consequência na fazenda ou no negócio                                                       | Prova                       |
| ------- | ---------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------- | --------------------------- |
| EST-01  | Estornar uma transferência em trânsito e depois recebê-la                                | 100 sacos viram 200; estoque e custo errados                                                | Código do banco relido      |
| FIN-01  | Baixa parcial não olha a aprovação                                                       | Título de R$ 80 mil pendente ou recusado pode ser pago em R$ 79.999,99                      | Código do banco relido      |
| FIN-02  | LCDPR lê só 1.000 linhas                                                                 | Livro entregue à Receita incompleto, sem aviso; "Sincronizar" pode apagar lançamento válido | **Teto confirmado ao vivo** |
| SAN-02  | "Agendar" do calendário sanitário grava o lote inteiro                                   | Brucelose B19 registrada em macho e vaca adulta; é vacina só de fêmea de 3 a 8 meses        | Código relido               |
| FRO-01  | No celular, "horas" de caminhão, picape e moto são gravadas como km                      | Custo do serviço sai uma fração do real                                                     | Código                      |
| FRO-02  | Horímetro aceita um dígito a mais                                                        | Contamina custo/hora, depreciação e plano de revisão, e trava as leituras certas            | Código                      |
| SAAS-01 | Assinante recorrente que para de pagar nunca fica inadimplente                           | Você entrega o sistema de graça por tempo indeterminado                                     | Código do banco relido      |
| LAND-01 | Google Analytics e Pixel carregam mesmo com "Só essenciais", inclusive no sistema logado | Contradiz a própria Política de Privacidade (LGPD)                                          | Código                      |
| LAND-02 | Termos e Privacidade publicados como "minuta", sem empresa e sem foro                    | Contrato frágil com todo cliente                                                            | Código; depende de você     |

## O que mais pesa no dia a dia (P1, por perfil)

**Dono**

- Margem de 100% quando o animal vendido não tem custo de origem, sem aviso (V-11, visto ao vivo).
- "Arrobas produzidas" soma animal morto, roubado e doado (REB-01).
- O fechamento do confinamento não mostra o custo da arroba produzida, o número que decide o próximo giro (CONF-03), e o custo segue o lote atual do animal (CONF-01).
- O painel não responde primeiro ao que o dono pergunta (PNL-04) e mostra "R$ 0" quando a consulta falha (PNL-03).

**Capataz e curral**

- "Nasceu" no Modo Campo não registra o parto: a vaca segue prenha (REP-01).
- Diagnóstico de gestação já vem marcado "Prenha" (REP-02): na pressa, vaca vazia vira prenha.
- Dose "1 ml/50 kg" fora do formato exato vira dose fixa (SAN-04): subdose ou intoxicação no registro.
- O segundo lote vacinado sem sinal pode ser descartado (SAN-03).
- Abastecimento sem sinal só sobe quando alguém abre a tela do escritório (FRO-03).

**Escritório**

- O campo de data troca 31/02 por 03/03 em silêncio, em 67 arquivos (V-03, visto ao vivo).
- Depósito recém-criado não aparece no cadastro do produto (V-07, visto ao vivo).
- Mês fechado pela emissão impede lançar nota que chega atrasada (CMP-01).
- Título vindo de comissão, frete ou serviço sanitário pode ser alterado no Financeiro e deixar a origem incoerente (FIN-06).
- O formulário fecha com Esc ou clique fora e perde o digitado (UX-01).

**Veterinário**

- Manejo agendado para vários animais perde a lista (SAN-01).
- Farmácia veterinária pede CREA em vez de CRMV (V-06).

## Comercial e landing

- A página diz o que o sistema faz, mas não **para quem é** (cria, recria, engorda, confinamento, ciclo completo) nem mostra tela real (LAND-08, LAND-09). O título "Tecnologia de Precisão que Transforma sua Produção" serviria a qualquer produto (LAND-03).
- Promessas a ajustar: "colheita" no login (não há agricultura) e bastão/balança no iPhone, onde a conexão não funciona (LAND-05, LAND-06).
- Pedido de contato fica numa tabela e ninguém é avisado (LAND-07): lead perdido.
- O cliente aumenta sozinho o próprio limite de cabeças pelo campo "tolerância" (SAAS-02), e os submódulos que diferenciam os planos não são aplicados (V-08).
- Cinco relatórios que todo cliente vai pedir ainda faltam (REL-05), e o PDF sai como imagem da tabela (REL-04).

## Integração entre módulos

| Cadeia                                                   | Situação                                                                                |
| -------------------------------------------------------- | --------------------------------------------------------------------------------------- |
| Pesagem → GMD → painel e projeção                        | ✅ ao vivo                                                                              |
| Manejo sanitário → estoque → custo → carência → embarque | ✅ ao vivo; ❌ agendamento em massa e pelo calendário                                   |
| Compra de gado → animais → pesagem → contas a pagar      | ✅ ao vivo; ⚠️ "a chegar" conta como quarentena e rebanho (V-12)                        |
| Embarque → acerto → contas a receber → DRE               | ✅ ao vivo; ⚠️ por animal ou categoria não vira arroba na nota nem no contrato (ROM-01) |
| Recebimento → banco → painel                             | ✅ ao vivo                                                                              |
| Transferência entre fazendas → estoque                   | ❌ EST-01                                                                               |
| Contas a pagar → aprovação → pagamento                   | ❌ FIN-01, FIN-03                                                                       |
| Baixas → LCDPR e contabilidade                           | ❌ FIN-02, FIN-05                                                                       |
| Devolução ao fornecedor → DRE e retenções                | ❌ CMP-02, CMP-03                                                                       |
| Trato → estoque → custo do lote                          | ✅ código; ⚠️ mudar a data perde centro de custo e lote (NUT-01)                        |
| Máquina → pasto e lote → custo do animal                 | ⚠️ custo do operador não chega ao animal (FRO-06)                                       |
| Manejo e reforma de pasto → custo da arroba              | ⚠️ não entra (PAS-03)                                                                   |
| Assinatura no gateway → bloqueio da conta                | ❌ SAAS-01                                                                              |

## Limites desta análise

- Não foram testados ao vivo: reprodução, trato, rotação e reforma de pasto, confinamento, cotação e nota de entrada, conciliação, crédito rural, aprovações, frota, contratos e hedge, pagamento da assinatura e modo sem sinal. Os achados dessas áreas vêm de leitura de código e do banco.
- Vistos só em parte: painel do super admin, telas de cotação e inventário, casos clínicos e receituário.
- Funrural na compra para recria, forma do LCDPR e uso comercial do indicador CEPEA precisam de contador e advogado.

Detalhes: `levantamento/`. Execução: `02-PLANO-IMPLEMENTACAO.md`.
