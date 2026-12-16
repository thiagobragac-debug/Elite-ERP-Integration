# Proposta: Funrural na compra de gado de produtor PF (COM-18, item 5)

Estado: **decidido pelo dono (configurável) e implementado na branch; migration 20270309100000 ensaiada em rollback, ainda não aplicada.** Depende de decisão do dono e de confirmação do contador (D-04).

## O que existe hoje

- A **nota de entrada** (insumos) já retém Funrural quando o fornecedor é produtor PF e a empresa é PJ (PCT-25): alíquota configurável, SENAR 0,2%, resto INSS, títulos a recolher.
- A **compra de animais** (`rpc_registrar_compra_animais`, tela Compra de Animais) **não** retém nada: o título a pagar sai pelo valor cheio, categoria "Compra de Animais". Conferido na definição viva do banco e na tela.

## Regra proposta (para o contador confirmar)

| Ponto                | Proposta                                                                                                                                                                                                                                                                                          |
| -------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Quando retém         | Vendedor é **produtor rural PF** e o **comprador é PJ** (`tenant_config_fiscal.tipo_pessoa = 'PJ'`). Comprador PF não retém. Vendedor PJ ou produtor que contribui sobre a folha: não retém (cadastro do fornecedor com um campo "Funrural: retém / não retém", padrão = retém para PF).          |
| Alíquota (padrão)    | 1,3% (INSS 1,2% + RAT 0,1%) + 0,2% SENAR = **1,5%** do valor bruto dos animais. Configurável em Configuração fiscal (já existe `funrural_aliquota`); o padrão provisório da D-04 continua valendo até o contador responder.                                                                       |
| Base                 | Valor bruto dos animais da compra. Frete, comissão do corretor e despesas destacadas **ficam fora** da base.                                                                                                                                                                                      |
| Quem retém e recolhe | A empresa compradora (sub-rogação): desconta do produtor e recolhe.                                                                                                                                                                                                                               |
| Onde lança           | Dois títulos **a pagar** ao fisco (INSS/RAT e SENAR), vencimento no dia 20 do mês seguinte à compra, categoria "Funrural a recolher" (a mesma da nota de entrada). O título ao produtor sai pelo valor **líquido** (bruto − retenção); a soma dos títulos ao produtor não pode passar do líquido. |
| Onde mostra          | Tela Compra de Animais: linha "Funrural retido (1,5%)" no resumo, com o líquido a pagar ao produtor; mesma linha na Nota de compra gerada.                                                                                                                                                        |
| Servidor             | Em `rpc_registrar_compra_animais`: ler a alíquota de `p_nota`, validar que a soma de `p_contas` não passa do líquido e gerar os dois títulos, no mesmo molde de `rpc_registrar_nota_entrada`. Migration `20270309…`, ensaio com rollback e cenário `ZZ25`; só aplica com seu OK.                  |

## Decisão do dono (15/12/2026): o usuário configura

A retenção **não** fica fixa nem ligada por regra do sistema: cada empresa configura em Configuração fiscal (mesma tela do Funrural da nota de entrada):

- **Reter Funrural na compra de animais de produtor PF:** liga/desliga (padrão **desligado**, como hoje, até o contador responder).
- **Alíquota INSS/RAT e alíquota SENAR:** campos editáveis (padrão provisório 1,3% e 0,2%).
- **Dia de vencimento do recolhimento:** padrão 20 do mês seguinte.
- Por fornecedor: campo "Funrural: retém / não retém" (padrão retém para PF; some quando a empresa é PF ou o vendedor é PJ).
- Na tela Compra de Animais o usuário vê a linha "Funrural retido" já calculada e pode **zerar na própria compra** (com motivo) quando não couber.

Implementação (servidor: `rpc_registrar_compra_animais` recriada a partir da definição viva, migration `20270309…`, ensaio com rollback e cenário `ZZ25`) só começa com o seu OK; aplicar no banco vivo pede autorização separada.
