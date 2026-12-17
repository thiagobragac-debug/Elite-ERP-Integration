# REB-32 — inventário de leitura das tabelas do rebanho (17/12/2026)

Como foi feito: tabelas do banco vivo cuja política de leitura só confere a empresa; uso em `src/` seguindo os imports até a tela; visões e funções que rodam com a permissão do usuário; políticas e gatilhos que consultam a tabela. Conferido na tela (5180) com cada módulo sozinho simulado, 56 rotas: nenhuma pede tabela negada, fora o menu e o sino, que servem só à Pecuária.

Etapas já aplicadas: 1 (`pesagens`, `nutricao_animais`, `eventos_reprodutivos`: só Pecuária) e 2 (`animais`: Pecuária, Financeiro, Vendas, Frota, Mercado, Estoque, Administração).

"Pecuária" = o módulo ou qualquer tela dele. O administrador lê tudo. A restrição por fazenda continua valendo em todas.

## Etapa 3 — proposta (migration 20270406120000, não aplicada)

| Tabela                                                                                                                                                                                                                                                         | Quem lê além da Pecuária                           | Onde é usada fora da Pecuária                                                                                         |
| -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `lotes`                                                                                                                                                                                                                                                        | Financeiro, Frota, Mercado, Estoque, Administração | ratear título e lançamento; apontamento e frete; ponto de equilíbrio e alerta; saída de insumo; edição pela auditoria |
| `pastos`                                                                                                                                                                                                                                                       | Frota, Estoque, Administração                      | apontamento de máquina; saída de insumo para pasto                                                                    |
| `historico_movimentacao_animal`                                                                                                                                                                                                                                | Financeiro, Frota                                  | visões de CPV e de frete por animal                                                                                   |
| `romaneios`                                                                                                                                                                                                                                                    | Vendas, Financeiro, Frota                          | nota de saída e painel de vendas; margem; frete ligado ao romaneio                                                    |
| `romaneios_animais`                                                                                                                                                                                                                                            | Vendas, Financeiro                                 | margem do romaneio na nota                                                                                            |
| `lotes_compra`                                                                                                                                                                                                                                                 | Compras, Vendas, Financeiro, Frota                 | exclusão de parceiro (ver abaixo); CPV e frete                                                                        |
| `receitas_veterinarias`                                                                                                                                                                                                                                        | Estoque, Frota                                     | carrinho de saída de insumo com receita                                                                               |
| `periodos_rebanho`                                                                                                                                                                                                                                             | Administração                                      | fechamento do rebanho em Configurações                                                                                |
| `confinamento`, `pasto_movimentacoes`, `pasto_manejos`, `reformas_pasto`, `reforma_etapas`                                                                                                                                                                     | ninguém                                            | —                                                                                                                     |
| `tratos`, `custos_animal`, `leituras_cocho`, `nutricao_estornos`, `dietas`, `dietas_versoes`                                                                                                                                                                   | ninguém                                            | —                                                                                                                     |
| `sanidade`, `sanidade_animais`, `sanidade_casos`, `calendario_sanitario`, `responsaveis_tecnicos`, `protocolo_sanitario_templates`, `protocolo_sanitario_etapas`                                                                                               | ninguém                                            | o menu consulta `sanidade` para o aviso da própria Pecuária                                                           |
| `estacoes_monta`, `estacao_monta_matrizes`, `estacao_monta_touros`, `exames_andrologicos`, `protocolos`, `protocolos_reprodutivos`, `protocolo_animais`, `protocolo_etapas`, `protocolo_templates`, `protocolo_template_etapas`, `protocolo_template_revisoes` | ninguém                                            | —                                                                                                                     |
| `romaneio_historico`, `romaneio_acerto_ajustes`, `romaneio_acerto_categorias`                                                                                                                                                                                  | ninguém                                            | —                                                                                                                     |

**Por que Compras lê `lotes_compra`:** a exclusão de fornecedor conta as compras de gado dele. Sem ler, a conta dá zero, o fornecedor é excluído e a compra perde o vínculo, sem aviso (a chave é `ON DELETE SET NULL`).

**Fora da lista:** `reforma_parametros` (reforma tributária, não pasto) e `sanidade_doencas` (catálogo de doenças).

## Auditoria — proposta separada (migration 20270406130000, não aplicada)

`audit_logs` guarda a linha inteira, antes e depois, de animais, pesagens, contas, contas bancárias, contratos e notas. Hoje qualquer login da empresa lê tudo: é um atalho por cima das etapas 1 a 3 e das permissões do Financeiro.

| Quem                          | Passa a ver                                   |
| ----------------------------- | --------------------------------------------- |
| Administrador e Administração | tudo                                          |
| Qualquer pessoa               | o que ela mesma fez (Minha conta > Segurança) |
| Cada módulo                   | só os registros das tabelas do próprio módulo |

Tabela que não está na lista só aparece para Administração. Limite conhecido, que já existe hoje: a auditoria não separa por fazenda.

## Fora do rebanho, para outro pacote

Continuam legíveis por qualquer login da empresa, entre outras: tabelas da Frota (`maquinas`, `abastecimentos`, `manutencao_frota`, `frota_*`), `notas_fiscais`, `saas_invoices`, `periodos_contabeis`, `tenant_config_fiscal`, `market_alerts`, `mercado_precos_manuais`.
