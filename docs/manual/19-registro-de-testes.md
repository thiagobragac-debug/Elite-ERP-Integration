# Registro de testes contra repetição

## Para que serve

Garantir que cada teste novo procura algo novo, e que nada é corrigido duas vezes sem alguém perceber.

Consulte **antes** de testar e atualize **depois**. Regras no fim da página.

## Estamos em laço? Resposta medida em 24/12/2026

Foram contadas, no histórico do projeto, todas as correções dos 14 lotes.

| O que foi medido                       | Resultado                                                                 |
| -------------------------------------- | ------------------------------------------------------------------------- |
| Regras do banco (funções) alteradas    | 198                                                                       |
| Alteradas em um só lote                | 177 (89%)                                                                 |
| Alteradas em dois lotes                | 19                                                                        |
| Alteradas em três lotes                | 2 (estorno de estoque e baixa de máquina)                                 |
| Arquivos de tela e apoio alterados     | 561, sendo 303 em um só lote                                              |
| Telas alteradas em cinco ou mais lotes | 16, quase todas nos lotes que passaram em todas as telas (6, 11, 13 e 14) |

Nas 21 regras do banco que mudaram mais de uma vez, a descrição de cada mudança mostra assuntos diferentes. Exemplo: o estorno de estoque mudou por causa da transferência entre fazendas, depois da conta a pagar ligada à entrada, depois da requisição que precisava voltar a "a atender".

**Conclusão:** nas regras do banco não há laço. Nas telas houve repetição em cinco **tipos** de defeito, descritos abaixo.

## O que se repetiu, e por quê

A causa foi sempre a mesma: corrigimos o lugar onde o defeito apareceu, não todos os lugares iguais.

| Tipo de defeito                            | Onde apareceu                                           | O que encerra o assunto                                                                                                                     |
| ------------------------------------------ | ------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------- |
| Número **escrito** com ponto ("2185.5 kg") | Lotes 11, 12 e 14, e duas vezes em 24/12/2026           | `numeroNaTela`, `quantidadeNaTela` e `travasDeRelatorios`. A última versão olha a unidade (kg, ha, @, L, km, UA), não o nome do campo       |
| Número **lido** errado ("5.000" virava 5)  | Lotes 6, 13 e 14, e 24/12/2026 (recebimento de compras) | `campoDeNumero` e `travasDeFormulario`: nenhum campo usa mais o leitor do navegador. Onde o campo é texto livre, a leitura é por `numeroBr` |
| Lista cortada em 1.000 linhas              | Lotes 2, 11 e 14                                        | `listasInteiras` e `travasDeRelatorios`                                                                                                     |
| Data um dia ou três horas fora             | Lotes 11 e 14                                           | `dataSemFuso` e `travasDeRelatorios`                                                                                                        |
| Operação que mudava um mês já fechado      | Lotes 8 e 14                                            | `cenario_lote8_mes_fechado` e `cenario_lote14_ano_da_fazenda`                                                                               |

## Defeitos que as próprias correções criaram

| Defeito                                                          | Criado em | Corrigido em               | Chegou a cliente?            |
| ---------------------------------------------------------------- | --------- | -------------------------- | ---------------------------- |
| Trava de metas do lote recusava compra que elevasse o peso médio | Lote 6    | Lote 7                     | Não verificado               |
| Área e lotação do pasto cem vezes maiores                        | Lote 11   | Lote 12                    | Não, foi antes da publicação |
| Peso "1.200" lido como 1,2 kg na compra                          | Lote 13   | Lote 13, antes de publicar | Não                          |

Depois do Lote 14, a leitura do código para o manual achou 15 pontos novos, já corrigidos, e 20 graves ainda por reproduzir. Dois tipos eram repetidos: número escrito com ponto e número lido errado. A lista está em `docs/analise-2026-12-23/03-ACHADOS-DO-MANUAL.md`.

As três correções da tabela ganharam trava. A coluna "Voltou" da tabela de rodadas, no plano, marca zero porque conta só defeito corrigido que reapareceu no mesmo lugar; ela não mostrava os cinco tipos acima. Por isso este registro passa a contar **por tipo**.

## Ângulos já usados (não repetir)

| Rodada     | Ângulo                                                                   |
| ---------- | ------------------------------------------------------------------------ |
| Lote 6     | Peão no curral, celular, sinal caindo e pressa                           |
| Lote 7     | Dono conferindo as contas, com data passada, morte e estorno             |
| Lote 8     | Contador com o mês fechado, 39 operações                                 |
| Lote 9     | Motorista sem sinal e duas pessoas na mesma ordem de serviço             |
| Lote 10    | Dono de duas fazendas, 20 mil apontamentos de máquina                    |
| Lote 11    | Quem recebe o relatório sem ter o sistema; conta quase vazia             |
| Lote 12    | Visitante do site: sem JavaScript, 320 px, letra dobrada, teclado        |
| Lote 13    | Wi-Fi sem internet, celular deitado, tela parada (busca em laço)         |
| Lote 14    | Hora de pagar, tema escuro, acesso limitado, ano inteiro, dado esquisito |
| 24/12/2026 | Rotina completa no banco real, na conta de teste                         |
| 24/12/2026 | Compra nova e chegada, com GTA e com justificativa                       |
| 24/12/2026 | Leitura do código para escrever este manual, módulo por módulo           |

## Ângulos ainda não usados (escolher daqui)

1. Celular de verdade, Android e iPhone. Até hoje o celular foi simulado no navegador.
2. Balança e leitor de brinco reais.
3. Duas pessoas ao mesmo tempo no mesmo animal, título ou pedido (só a ordem de serviço foi testada assim).
4. Volume no rebanho e no financeiro: dezenas de milhares de animais e lançamentos.
5. Conta com o módulo de Frota contratado, gravando pelas telas no banco real.
6. Contratos, pedidos e hedge pelas telas, com plano que os inclua.
7. Importar uma planilha real de rebanho até o fim, pela tela.
8. Fazenda que muda de plano ou deixa de pagar no meio do mês.
9. Restaurar uma cópia de segurança.
10. Uma ou duas pessoas da fazenda usando por algumas semanas. Nenhuma simulação substitui isso.

## Regras antes de cada teste

1. **Procure o assunto aqui e na seção "O que foi testado" do manual do módulo.** Se já há prova automática e o módulo não mudou desde então, não refaça à mão: a verificação automática cobre.
2. **Escolha um ângulo da lista de não usados** e anote antes de começar.
3. **Achou um defeito: procure todos os iguais no sistema antes de corrigir o primeiro.** A trava vale para o tipo de defeito, não para o lugar.
4. **O mesmo tipo pela segunda vez: pare.** Descubra por que a trava anterior deixou passar e conserte a trava.
5. **Cada correção passa pela verificação completa antes de publicar**, porque três correções criaram defeito novo.
6. **Quando parar:** duas rodadas seguidas, com ângulos novos, sem defeito grave. Depois disso, o próximo passo é uso real, não mais simulação.

## O que roda sozinho a cada envio

- Cerca de 2.900 testes automáticos, incluindo as travas citadas aqui (`src/__tests__/unit`).
- Tipos, regras de código, formatação e auditoria de segurança.

O que precisa ser rodado à mão, sempre com desfazer no fim: os cenários de banco (`supabase/tests/cenario_*.sql`). Os 21 que cobrem os 14 lotes foram rodados em 24/12/2026 no banco completo: 19 passaram de primeira e 2 depois de corrigir o próprio cenário (o sistema estava certo). Os cenários mais antigos não foram repetidos nesta data.
