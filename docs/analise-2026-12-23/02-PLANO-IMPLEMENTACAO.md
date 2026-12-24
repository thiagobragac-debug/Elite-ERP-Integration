# Plano de implementação para a Sonnet

Feito para gastar poucos tokens: **um lote por sessão**, cada um com arquivos próprios. A sessão lê só os achados do lote, não os relatórios inteiros.

## Como usar

Abra uma sessão nova na pasta `C:\Saas`, modelo Sonnet, e cole:

```
Execute o LOTE <N> de docs/analise-2026-12-23/02-PLANO-IMPLEMENTACAO.md.
Leia só as "Regras" e o seu lote. Para cada ID, leia apenas o trecho dele com o comando da seção "Ler um achado".
Não releia relatórios inteiros nem outros lotes. Ao terminar, rode as verificações do lote e me dê um resumo curto.
```

### Ler um achado

Bash, trocando o ID (funciona para todos, menos os V-):

```
awk '/^#+ REB-01 /{f=1;print;next} f&&/^#/{exit} f' docs/analise-2026-12-23/levantamento/*.md
```

Achados P2/P3 e V- ocupam uma linha: `grep -hE "(^- |\| )FIN-08" docs/analise-2026-12-23/levantamento/*.md`

## Regras (valem para todo lote)

1. **O achado é pista, não verdade.** Antes de alterar, confirme no código atual. Se já estiver corrigido, registre e siga.
2. **Funções do banco:** siga `docs/convencoes-de-migrations.md`: ler a definição viva, recriar a função inteira e colocar a guarda de md5. Nome de arquivo maior que `20270425200000`.
3. **Nunca aplicar migration no banco real sem o OK do dono.** Entregue o arquivo e o ensaio.
4. **Ensaio de SQL sempre em `BEGIN; … ROLLBACK;`.** Os arquivos `supabase/tests/cenario_*.sql` não têm rollback próprio: rodar direto grava em cliente real.
5. Teste na tela só no tenant **ZZ FAZENDA ANALISE 1223** (já tem fazenda, pasto, lote, animais, estoque, romaneio e compra). Acesso: "Esqueci minha senha" ou peça ao dono.
6. Regra de negócio vai no servidor (RPC, gatilho ou CHECK) **e** na tela, com mensagem que diga o que fazer.
7. Mensagens em português simples, sem status técnico (`EM_TRANSITO` → "em trânsito").
8. Cada correção ganha um teste (Vitest para lógica, cenário SQL para função). Ao final: `npm run type-check`, `npx eslint <arquivos alterados>` e `npx vitest run <pastas alteradas>`.
9. Um commit por ID ou grupo pequeno. Não fazer push.
10. Preserve o que funciona (tabela em `levantamento/05-testes-ao-vivo.md`): são as travas que dão valor ao produto.

## Decisões do dono (não bloqueiam os lotes 1 a 4)

| #    | Decisão                                                                         | Minha recomendação                                                                                         |
| ---- | ------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------- |
| D-01 | Texto final de Termos e Privacidade: razão social, CNPJ, foro (LAND-02, **P0**) | Advogado revisar; é pré-requisito para vender                                                              |
| D-02 | Para onde vai o aviso de novo contato do site (LAND-07)                         | **Decidido 23/12: notificação no celular e e-mail**                                                        |
| D-03 | Uso comercial do indicador CEPEA (MER-01)                                       | Pedir autorização ou contratar; até lá, cotação própria do cliente como padrão                             |
| D-04 | O que cada plano inclui (V-08, SAAS-06)                                         | Diferenciar por cabeças e por módulo; financeiro básico em todos; Confinamento e Frota a partir do Engorda |
| D-05 | Funrural na compra para recria e LCDPR por CPF (CPG-01, FIN-15)                 | Contador rural validar antes de mexer                                                                      |
| D-06 | Copilot (UX-10): remover ou fazer de verdade                                    | **Decidido 23/12: removido**                                                                               |

---

## LOTE 1 — Dinheiro e estoque que não fecham (P0)

**IDs:** EST-01, FIN-01 (= ADM-02), FIN-03, FIN-16

> **Situação (23/12/2026): implementado e aplicado no banco (65 verificações); telas ainda não publicadas.** Migration: `supabase/migrations/20270426100000_transferencia_e_alcada_sem_furo.sql`. Cenário: `supabase/tests/cenario_lote1_transferencia_e_alcada.sql`.

- EST-01: em `estornar_movimentacao`, transferência com status diferente de `RECEBIDA` recusa e manda usar "Cancelar transferência". Se `RECEBIDA`, marcar o documento como estornado.
- FIN-01 e FIN-03: função única `fn_titulo_exigir_aprovado`, chamada em baixa total, parcial, em lote, compensação de adiantamento, conciliação e liquidação de financiamento. Parcelas somam o grupo; trocar valor ou favorecido reabre a aprovação.
- **Pronto quando:** (a) enviar 100, tentar estornar: recusa, e saldo A + B + trânsito não muda; (b) título acima da alçada não recebe nem R$ 0,01 pendente ou recusado; (c) dividir em 3 parcelas não escapa da alçada.

## LOTE 2 — LCDPR e contabilidade completos (P0)

**IDs:** FIN-02, FIN-05, FIN-11, EST-07, REL-11

> **Situação (23/12/2026): implementado, testado e aplicado no banco; telas ainda não publicadas.** Migration: `supabase/migrations/20270426200000_livro_caixa_sem_corte.sql` (livro caixa parava em 20.000 movimentos).
>
> **Regra para os próximos lotes:** `.limit(5000)` não funciona, o servidor entrega no máximo 1.000 linhas. Tudo o que soma, exporta ou compara usa `lerTudo` (`src/utils/supabasePaging.ts`), com `.order('id')` no fim; o que é fiscal usa `{ completo: true }`.

- Trocar as leituras por `fetchAllRows` (`src/utils/supabasePaging.ts`), com ordenação estável. "Sincronizar" aborta se alguma fonte vier incompleta.
- Varrer `src` por consultas que somam ou exportam sem paginar.
- **Pronto quando:** com 1.200 baixas simuladas (mock no teste), o arquivo tem 1.200 linhas e a conferência aponta 0 órfãos.

## LOTE 3 — Sanidade e reprodução confiáveis (P0/P1)

**IDs, nesta ordem:** SAN-01 (+ V-05), SAN-02, SAN-03, SAN-04, REP-01, REP-02, V-06, V-15, SAN-08

> **Situação (23/12/2026): implementado e ensaiado com rollback (32 verificações novas e 76 de regressão), com SAN-05 incluído, e aplicado no banco; telas ainda não publicadas.** Migration: `supabase/migrations/20270427100000_sanidade_agendamento_e_dose.sql`. Cenário: `supabase/tests/cenario_lote3_sanidade_reproducao.sql`.

- SAN-01 primeiro: `sanidade.alvo_animais uuid[]` gravado no agendamento e usado na confirmação. A tela de edição deve aceitar "Seleção (N animais)" como alvo válido.
- SAN-02 depende dele: o calendário agenda só os animais do grupo.
- SAN-04: "1 ml/50 kg", "1 ml por 50 kg" e "0,02 ml/kg" calculam pelo peso; texto não entendido é recusado, nunca vira dose fixa.
- REP-02: diagnóstico começa sem marcação e exige escolha por animal.
- **Pronto quando:** lote misto com 2 bezerras pendentes de B19: agendar, confirmar, e só as 2 constam; "Nasceu" no Modo Campo cria o parto e tira a matriz de prenha.

## LOTE 4 — Cobrança, limites e acesso (P0/P1)

> **Situação (23/12/2026): implementado, ensaiado com rollback e aplicado no banco (31 de 31 verificações, antes e depois de aplicar); as 8 Edge Functions que usam o código alterado foram publicadas; telas ainda não publicadas.** Migration: `supabase/migrations/20270427200000_cobranca_limites_e_acesso.sql`; cenário: `supabase/tests/cenario_lote4_cobranca_limites_acesso.sql`. Ordem: banco, depois Edge Functions (`saas-*` e `tenant-export`), depois telas. Achado extra corrigido: quem aprovou solicitação de compra também não podia ser desligado. Testado ao vivo na conta ZZ com o Asaas de testes: contratação por Pix, segunda cobrança substituindo a primeira ainda não vencida, "Pagar agora", exportação da própria conta e recusa (403) para outra empresa. No Pagar.me de testes: contratação por cartão na tela, aviso real de pagamento recebido, fatura paga e plano trocado (a conta ZZ ficou no Plano Cria, com assinatura de teste ativa). Também ao vivo: com mensalidade vencida, contratar e trocar de plano são recusados (409), sem cobrança nova e sem cancelar a vencida. Super admin sem sessão de suporte (403) passou no teste automático do código da função (`src/utils/acessoFuncoesCobranca.test.ts`); **falta só ao vivo**, porque exige o login do dono. `saas-webhook-receiver`, `saas-purge-tenants` e `saas-gateway-health` não usam os trechos alterados e não foram republicadas.

**IDs:** SAAS-01, SAAS-02, SAAS-03, SEG-01, ADM-01, SAAS-05, SAAS-08

- SAAS-01: evento de atraso sem fatura local cria a fatura; rede de segurança no job diário.
- Testar em transação com rollback e no sandbox do gateway. Nunca com cliente real.
- **Pronto quando:** tenant simulado com 40 dias de atraso vira `suspenso`; tolerância digitada pelo cliente não aumenta o limite; super admin sem segundo fator recebe 403 nas funções; usuário com histórico pode ser desligado sem apagar o histórico.

## LOTE 5 — LGPD e promessas do site (P0/P1)

> **Situação (23/12/2026): migration aplicada no banco e função `lead-aviso` publicada (5 de 5, antes e depois de aplicar); telas testadas, ainda não publicadas.** Falta provar a chegada da notificação num aparelho: ninguém ativou o aviso ainda. Migration: `supabase/migrations/20270428100000_site_aviso_de_contato_e_texto_do_login.sql`; cenário: `supabase/tests/cenario_lote5_contato_do_site.sql`. Prova no navegador com Analytics, Pixel e chat simulados: com "Só essenciais", nenhuma chamada no site nem em `/painel`; com "Aceitar", só no site, e ao sair dele a página recarrega sem os rastreadores. LAND-07: celular obrigatório, município, estado e sistema de produção no formulário, WhatsApp depois do envio (só com `landing_whatsapp` preenchido), contador no menu do painel SaaS. **O e-mail só sai com `EMAIL_API_KEY` e `EMAIL_FROM` configurados**; hoje nenhum e-mail do sistema sai por isso. A versão dos termos mudou para 2026-12-23: todos os usuários confirmam a leitura de novo no próximo acesso.

**IDs:** LAND-01, LAND-05, LAND-06, LAND-07 (após D-02), LAND-21, UX-10 (após D-06)

- **Pronto quando:** com "Só essenciais", nenhuma chamada a `googletagmanager.com` ou `facebook.net` no site nem em `/painel`; nenhum texto público fala em colheita; bastão e balança dizem em que aparelho funcionam.

## LOTE 6 — Entrada de dados segura em todo o sistema (P1)

> **Situação (23/12/2026): implementado, testado nas telas com a conta ZZ e aplicado no banco (16 de 16, antes e depois de aplicar); telas ainda não publicadas.** Migration: `supabase/migrations/20270428200000_lotes_metas_possiveis.sql`. Cenário: `supabase/tests/cenario_lote6_metas_do_lote.sql`.
>
> - **V-03:** data que não existe fica na tela com aviso e o painel não envia (`src/utils/dataDigitada.ts`).
> - **UX-01:** Esc, X e clique fora perguntam; "Sair e guardar rascunho" grava na hora. Com dois painéis abertos, Esc fecha só o de cima. O botão "Cancelar" continua direto. Em oito formulários com lista de itens, o rascunho não guarda os itens, e a pergunta avisa.
> - **UX-02:** base única `CampoCombobox`; no celular a lista abre como folha com busca. "+ Criar" ficou por último, para o Enter não duplicar um cadastro existente.
> - **V-01, V-02:** faixas em `src/utils/limitesZootecnicos.ts`, iguais às do banco. Peso de saída igual ao de entrada é aceito quando não há GMD (vaca em manutenção).
> - **V-07:** `atualizarCadastro` cobre depósitos, lotes, pastos, parceiros e contas bancárias.
> - **V-10:** a comparação usa a última pesagem antes da data informada (`src/utils/referenciaPesagem.ts`).
> - **V-04:** o painel rola até o erro e avisa; o romaneio lista o que falta; a pesagem rápida confirma o que gravou.
> - **UX-03 (parcial):** `CampoNumero` e `CampoMoeda` em pesagem, abastecimento, contas a pagar e receber, baixa, nota de entrada, lote, pasto e fazenda. **Faltam 370 campos `type="number"`**, protegidos da roda do mouse até a migração; fazer junto com o lote que mexer em cada módulo.
> - **Travas:** `src/__tests__/unit/travasDeFormulario.test.ts` (campo numérico ou de data cru não pode aumentar) e `src/lib/cadastrosAtualizados.test.ts` (consulta nova de cadastro precisa entrar na lista).

**IDs:** V-03, V-01, V-02, V-07, V-04, V-10, UX-01, UX-02, UX-03

- Começar pelo V-03: um arquivo corrige 67 telas.
- UX-01: com algo digitado, Esc ou clique fora pergunta antes de fechar.
- UX-02: `SearchableSelect` e `AsyncSearchableSelect` com setas, Enter, Esc e `role="combobox"`.
- **Pronto quando:** 31/02 é recusado; pasto maior que a fazenda pede confirmação; lote com saída menor que entrada é recusado; depósito novo aparece na hora no cadastro do produto.

## LOTE 7 — Custo e resultado do gado (P1)

> **Situação (23/12/2026): implementado e testado; as 9 migrations estão aplicadas no banco; a última, 20270429100000 (compra a chegar), em 24/12/2026. Telas ainda não publicadas.** Cenários: `supabase/tests/cenario_lote7_compra_a_chegar.sql`, `cenario_lote7_rebanho.sql`, `cenario_lote7_custos.sql` e `cenario_lote6_metas_do_lote.sql` (atualizado).
>
> Migrations, na ordem:
>
> 1. `20270429050000_lotes_metas_por_gatilho`: conserta a trava de metas do Lote 6, que barrava o próprio sistema.
> 2. `20270429100000_compra_animais_a_chegar` (V-12): gado comprado fica "A chegar" até a chegada e não entra em rebanho, plano, custo nem lote. Aplicada em 24/12/2026.
> 3. `20270429200000_rebanho_evolucao_e_arrobas` (REB-01, REB-02): mudança de faixa de idade separada, perda em arrobas à parte, arrobas por fazenda.
> 4. `20270429300000_importar_animais_categoria` (REB-03, V-18): categoria da planilha não congela, salvo a escolhida.
> 5. `20270429400000_confinamento_custo_do_ciclo` (CONF-01, 02, 03): só o ciclo atual, e custo da arroba produzida.
> 6. `20270429500000_trato_mudar_data_mantem_custo` (NUT-01). Completou o centro de custo de 6 saídas de estoque antigas; outras 17 continuam sem, porque o trato delas não existe mais.
> 7. `20270429600000_custo_do_pasto_no_animal` (PAS-03): manejo diluído em 365 dias e reforma em 5 anos. O parâmetro `anosVidaReformaPasto` ainda não tem campo em Configurações.
> 8. `20270429700000_venda_sem_custo_de_origem` (V-11): aviso no romaneio, no acerto, no DRE e na nota.
> 9. `20270429800000_transferencia_entre_fazendas_no_historico`: achado da exploração.
>
> **Trava:** `src/__tests__/unit/travaStatusAChegar.test.ts` (filtro de situação que esqueça "A chegar" reprova).

**IDs:** V-11, V-12, REB-01, REB-02, REB-03, CONF-01, CONF-02, CONF-03, NUT-01, PAS-03, V-18

- V-12 antes dos demais: levante todos os pontos que leem `QUARENTENA`.
- CONF-03: custo da arroba produzida = (custo total do ciclo − custo do boi magro) ÷ arrobas ganhas, com arroba = 15 kg de carcaça. Mostrar ao lado do preço de venda.
- REB-01: arrobas produzidas não contam morte, roubo e doação como produção; mostrar a perda à parte.
- **Pronto quando:** estoque final de cada categoria num mês é o inicial do mês seguinte; venda sem custo de origem mostra o aviso.

## LOTE 8 — Financeiro ligado às origens (P1)

> **Situação em 24/12/2026:** as 8 migrations estão aplicadas no banco real. Depois da aplicação, os três cenários deram 0 falhas (40 e 27 conferências, 39 operações) e os dos Lotes 6 e 7 também. O código está em `correcoes/lote-8`, só local: nada enviado ao GitHub nem publicado. O FIN-17 foi decidido em 24/12/2026 (entra na regra): a migration `20270430900000_adiantamento_a_fornecedor_com_aprovacao` está pronta e ensaiada com rollback (`cenario_lote8_adiantamento_alcada`, 25 conferências, 0 falhas) e foi aplicada no banco real em 24/12/2026.
>
> Migrations, na ordem:
>
> 1. `20270430100000_titulo_reconhece_todas_as_origens`: FIN-06 e PAS-01.
> 2. `20270430200000_financiamento_liquidar_com_mes_fechado_e_alcada`: FIN-04. Com alçada, a liquidação espera aprovação e pagamento; dá para desistir.
> 3. `20270430300000_estorno_reabre_a_conciliacao`: FIN-07.
> 4. `20270430400000_compra_competencia_e_devolucao`: CMP-01, CMP-02, CMP-03 e FIN-09. Mês fechado nunca é reescrito: a devolução vira crédito já descontado.
> 5. `20270430500000_nota_do_romaneio_em_arroba`: ROM-01.
> 6. `20270430600000_quem_altera_nao_aprova`: FIN-18.
> 7. `20270430700000_entrada_sem_nota_com_conta_a_pagar`: EST-06.
> 8. `20270430800000_mes_fechado_protege_o_rebanho`: achado da exploração.
>
> **Travas:** `cenario_lote8_financeiro`, `cenario_lote8_compras`, `cenario_lote8_mes_fechado` e `src/lib/lote8Origens.test.ts`.

**IDs:** FIN-06, FIN-07, FIN-04, CMP-01, CMP-02, CMP-03, PAS-01, ROM-01, FIN-09, EST-06

- Regra: título com origem só muda valor, favorecido ou existência na origem. No Financeiro, permitir vencimento, conta e anexo, com o botão "Abrir origem".
- CMP-01: período confere a data de **entrada**, não a de emissão.
- **FIN-17 (novo, achado no Lote 1):** adiantamento a fornecedor (`registrar_adiantamento`) tira dinheiro do banco sem passar pela alçada, qualquer que seja o valor. Decisão do dono (24/12/2026): entra na regra "Contas a Pagar". Acima do limite vira pedido, em tabela própria; depois de aprovado, alguém confirma o pagamento e só aí o dinheiro sai.
- **FIN-18 (novo, achado no Lote 1):** quem altera valor ou fornecedor depois da aprovação reabre o item, mas, se também for aprovador, pode aprovar a própria alteração (`fn_approval_queue_prepara` mantém o solicitante original). Gravar quem reabriu e impedir que decida em `aprovacao_decidir` e `fn_aprovacao_avalia`.
- **Pronto quando:** cada origem do FIN-06 recusa exclusão pelo Financeiro; devolução reduz a compra no DRE, não vira consumo.

## LOTE 9 — Frota: medidor e campo (P0/P1)

**IDs:** FRO-01, FRO-02, FRO-03, FRO-04, FRO-11, FRO-12, FRO-13

- **Pronto quando:** caminhão no celular pede km; leitura 10× maior pede confirmação com motivo; abastecimento sem sinal sobe sozinho; "1.250,00" grava 1.250.

> **Situação em 24/12/2026: código pronto no branch `correcoes/lote-9`; duas migrations aplicadas no banco real em 24/12/2026** (`20270501100000` medidor, checklist e ordem de serviço; `20270501200000` ajuste do tanque).
>
> - As quatro condições do "pronto quando" passaram na tela, com respostas simuladas (o plano do tenant ZZ não inclui a Frota).
> - Cenários com rollback no banco real: `cenario_lote9_medidor` (36 conferências) e `cenario_lote9_oficina_e_tanque` (28), zero falha. Nos 13 cenários antigos da Frota, só as três falhas que já existiam sem as mudanças (B9, A2 e MER-11b).
> - **FRO-12** já tinha sido corrigido no Lote 6 (`numeroBr`). **FRO-16** saiu junto, antecipado. **UX-03:** mais 20 campos passaram para o campo brasileiro (oficina, plano preventivo, tanque e pneus); faltam 344.

## LOTE 10 — Frota: custo até o animal (P1)

**IDs:** FRO-05, FRO-06, FRO-07, FRO-08, FRO-09, FRO-10, FRO-14

- **Pronto quando:** custo do operador aparece no custo do animal uma única vez; depreciação não salta na troca de medidor; máquina reativada respeita o limite do plano.

> **Situação em 24/12/2026: código pronto no branch `correcoes/lote-10`; três migrations aplicadas no banco real em 24/12/2026** (`20270502100000` custo do operador e apontamento sem custo; `20270502200000` paradas, bomba e mês da ordem de serviço; `20270502300000` depreciação e limite do plano). Dependem das duas do Lote 9 e entram **antes** das telas.
>
> - As três condições do "pronto quando" passaram no cenário `cenario_lote10_frota_ate_o_animal` (41 conferências, zero falha, com rollback).
> - Telas conferidas no navegador com respostas simuladas: cadastro da máquina, apontamento, frete, bomba, indicadores e DRE.
> - Três cenários antigos mudaram de resultado esperado, por regra nova: `pct36c_horas_paradas`, `pct36c_indicadores` e `pct35_dre_economico`.
> - **UX-03:** mais 19 campos passaram para o campo brasileiro; faltam 325.
>
> **Regras novas, para quem usa:**
>
> - O custo do operador soma ao da máquina no animal. Se a categoria de mão de obra ou folha está marcada para rateio, ele não soma, para não contar duas vezes.
> - Em veículo de km, a mão de obra depende das horas do motorista (campo novo no apontamento e no frete). Em branco, entra só o veículo.
> - Depreciação: em cada mês, a maior entre o uso e o tempo, sem passar do valor de compra menos a revenda. Máquina parada também deprecia, então **o DRE econômico de meses antigos muda**.
> - Máquina parada = na oficina, aguardando peça ou bloqueada pelo checklist. Ordem aberta com a máquina trabalhando não conta.
> - O custo da ordem de serviço vai para o mês da conclusão.
>
> **Decisão comercial pendente:** implemento (grade, roçadeira) conta no limite de máquinas do plano, como já contava.

## LOTE 11 — Painel e relatórios (P1)

**IDs:** PNL-01 a PNL-05, REL-01 a REL-05

- Ordem do painel: caixa e contas da semana; cabeças e arrobas em estoque com valor a mercado; GMD × meta; alertas sanitários e de estoque; próximo lote a fechar.
- REL-05: inventário por categoria, movimentação do rebanho, GMD por lote, sanitário com carência e fechamento de confinamento, com fazenda, produtor, período e totais.
- **Pronto quando:** falha de consulta mostra "não foi possível carregar", nunca R$ 0; PDF tem texto selecionável e páginas numeradas.

> **Situação em 24/12/2026: código pronto no branch `correcoes/lote-11`; duas migrations aplicadas no banco real em 24/12/2026** (`20270503100000` painel somado no servidor; `20270503200000` relatórios de caixa com baixa parcial e saldo devedor de financiamento).
>
> - As duas condições do "pronto quando" passaram. Os 40 relatórios abrem na conta ZZ; PDF de 10 mil linhas sai em 2 segundos, com 1,2 MB.
> - Trava nova: um teste roda todos os relatórios derrubando uma consulta por vez e reprova o que não virar erro ou aviso (`falhasEPeriodos.test.ts`). Na primeira execução achou 17 consultas em 8 relatórios que falhavam caladas; corrigidas.
> - Relatórios novos: Inventário por Categoria, Movimentação do Rebanho, Ganho de Peso por Lote, Fechamento de Confinamento. Manejos Sanitários ganhou partida, validade, responsável e carência.
> - Retirados: código de relatórios que mostravam dado fictício ou de outro assunto (REL-01), e o botão "Filtros Avançados" que não fazia nada.
>
> **Regras novas, para quem usa:**
>
> - Relatório de caixa conta o dinheiro no dia em que andou, inclusive a parte paga de um título. Razão, Fluxo Mensal, Resultado por Centro e gasto de 90 dias **mudam** para quem usa baixa parcial.
> - A @ do rebanho usa o rendimento de carcaça da fazenda sobre todos os animais (antes: só os ativos, peso ÷ 30). A lotação do painel divide pela área em uso, como em Pastos.
> - Fluxo de Caixa: os cartões somam o período escolhido; o fôlego sempre desconta o vencido e o que vence nos próximos 30 dias, qualquer que seja o período.
> - A ficha do animal não é gerada se a carência não puder ser conferida.
> - A planilha começa com relatório, empresa, fazenda, período e data de emissão, antes da tabela.
> - Cada pessoa escolhe os indicadores do próprio painel.
>
> **Ficou para depois (REL-05):** DRE por fazenda lado a lado, extrato de movimentos por produto, reprodução por estação, custo da @ por lote e sanidade por campanha.
>
> **Melhorias anotadas:** a categoria que o animal tinha em cada data não é guardada (Evolução usa a de hoje e avisa); o painel abre com cerca de 80 consultas, muitas repetidas pelo cabeçalho e pelo menu; acerto de compra com parcela já paga em parte é recusado e pede estorno da baixa.

## LOTE 12 — Landing que vende (P1/P2)

> **Situação em 24/12/2026: aprovada pelo dono e já é a página de `/` no código; falta publicar.** Login, cadastro e definição de senha usam a mesma moldura (`src/pages/Auth/TelaAcesso.tsx`). A página antiga e as opções do painel que só ela usava foram retiradas. Sem migration: as colunas antigas de `system_settings` ficam no banco, sem uso. Código em `src/pages/Inicio/`; fotos do sistema em `public/telas/`.
>
> Medido em celular com 3G lento: primeira tela em 3 a 4 s, 243 KB, sem sumir e sem pular (a antiga baixava 594 KB). Zero falha de acessibilidade na página inicial, no login, no cadastro e na definição de senha, nos dois temas.
>
> **Antes de publicar:** cadastrar a variável `VITE_SITE_URL` no GitHub (sem ela não há imagem ao compartilhar nem mapa do site) e o número de WhatsApp no painel.
>
> **Achados ao trocar a página, já corrigidos:** falha no Google deixava o botão travado; a regra da senha era citada no erro mas não aparecia no cadastro; "link enviado" do esqueci a senha saía com cara de erro; no painel, editar pergunta ou depoimento não contava como alteração.

**IDs:** LAND-03, LAND-04, LAND-08, LAND-09, LAND-10 a LAND-20

- O dono quer página rica em conteúdo e **sem cara de IA**. Validar em rota separada antes de trocar a atual.
- Título sugerido: "Gestão de gado de corte, do curral ao caixa". Apoio: "Pesagem, sanidade, custo por arroba, compra, venda e LCDPR num sistema só. Funciona sem sinal no curral."
- Bloco "Para quem é", com um número concreto por perfil: cria (taxa de prenhez e desmama), recria (GMD e lotação), engorda e confinamento (custo da arroba), ciclo completo (resultado por fase). Telas reais no lugar do simulador.
- **Pronto quando:** em celular com 3G lento, a página não some nem pisca ao carregar.

## LOTE 13 — Rotina com menos cliques (P1/P2)

**IDs:** UX-04, UX-05, V-09, V-13, V-14, V-16, V-17, UX-06, UX-07, UX-09, UX-11

- **UX-23 (corrigido no Lote 4, 23/12/2026):** quando a tela não era baixada (servidor fora, internet ou versão nova publicada com a aba aberta), "Tentar Novamente" repetia o erro para sempre. Agora o botão recarrega a página e a mensagem explica (`ModuleErrorBoundary`).
- **UX-24 (corrigido, 23/12/2026):** no tema escuro, o cartão "Lote selecionado" (`BatchReproModal`) e o "Finalizando ciclo" (`CheckOutModal`) ficavam com letra branca em fundo branco.
- **UX-25 (corrigido, 23/12/2026):** a janela de pagamento (`EmbeddedCheckoutModal`) não rolava; no celular, o botão Pagar do cartão ficava fora da tela.
- **UX-26 (corrigido, 23/12/2026):** no teste grátis com cobrança pendente, "Vigência do plano" mostrava os dias até o vencimento da cobrança. Agora mostra o fim do teste, e cobrança cancelada não serve mais de data (`vigenciaDoPlano`).
- **UX-22 (corrigido, 23/12/2026):** abrir ou recarregar um endereço interno quando a sessão falhava ou vencia terminava em `/painel`. O app agora guarda o endereço nesta aba e volta a ele depois do login (`src/lib/destinoAposLogin.ts`); a página de um usuário não abre para outro que entre em seguida.

  > **Situação em 24/12/2026: feito no código, sem migration.** Insumo abre com 7 campos e a compra rápida com 9 (travas `ProductForm.enxuto` e `PurchaseForm.rapida`). Conferido na conta de teste: insumo, pasto, caixa e compra rápida gravados; pesagem feita sem sinal subiu sozinha e a recusada explicou o motivo.
  >
  > Feito: grupo Campo no menu e barra fixa no celular (UX-04); telas de dados nunca vêm de cópia velha (UX-05); sem vidro fosco nem títulos em maiúsculas (UX-06); aviso de sinal por tentativa real e um só lugar para as pendências (UX-07); ajuda por tela e dica de primeira visita (UX-09); rascunho que pergunta antes de voltar (UX-11); insumo enxuto (V-09); compra rápida (V-13); caixa em dinheiro (V-14); pasto "não avaliado" em vez de nota inventada (V-16); singular e plural certos e corretor diferente do comprador (V-17).
  >
  > **Para o contador validar:** o caixa em dinheiro vai no LCDPR com o código 000.

- Menu por função: capataz vê Pesar, Manejo, Nasceu, Morreu, Mudar lote, Trato e Abastecer a um toque.
- **Pronto quando:** cadastrar insumo mostra até 8 campos iniciais, e a compra rápida até 10.

## LOTE 14 — Restante P2/P3

**Achado no Lote 2 (UX-21):** listas de seleção de produtos e parceiros (`ProductForm`, `HealthForm`, `MovementForm`, `SalesOrderForm`, `EntryInvoiceForm` e outras) carregam só os 1.000 primeiros nomes; o item seguinte não aparece na busca. Trocar por busca no servidor (`AsyncSearchableSelect`). Só afeta cadastros grandes: o plano Arroba vende até 30.000 produtos.

Um módulo por sessão, só depois dos lotes 1 a 13. Listar com `grep -n "P2" docs/analise-2026-12-23/levantamento/<arquivo>.md`. Prioridade: REB-06, REB-10, CONF-04, CPG-02, ROM-03, ROM-05, FIN-08, EST-04, EST-05, VEN-02 e MER-02.

> **Situação em 24/12/2026: feito no código e no banco real.** Todas as mudanças `20270504100000` a `20270504250000` estão aplicadas, e também a `20270429100000` (Lote 7).
>
> Feito: os 11 prioritários, UX-21, os números com ponto no lugar da vírgula, os P2 e P3 listados nos cabeçalhos das migrations, e os achados da conferência geral (abaixo).
>
> **Publicadas em 24/12/2026:** as funções `tenant-export` e `admin-invite-user`. Exportar todos os dados passa a ser só de administrador (antes o perfil Financeiro conseguia).
>
> **Decisão do dono, sem mudança:** a chave `restringir_telas_no_servidor` continua desligada.
>
> **Não feito, com motivo:**
>
> - FIN-13 (juros da prorrogação como despesa financeira) e FIN-14 (conta bancária ligada só à empresa não é restrita por fazenda): dependem de decisão do dono.
> - REP-06, REP-07, REB-07, REB-12, ROM-02, ROM-04, CMP-06, PAS-04, NUT-03 e FRO-18, 21, 22, 23, 25, 27, 28, 29, 32, 36 e 37: são melhorias de uso, não erro de conta; ficam para depois da publicação.
> - Leitura ainda aberta dentro da mesma empresa: fatura do Tauze, custo dos produtos, permissões dos perfis em `profiles_view` e fretes. Ninguém de fora vê.
> - Consultas repetidas ao abrir o sistema (`saas_invoices` 3 vezes, `tenant_security_settings` 5 vezes).

---

## Rotina de conferência (combinada em 23/12/2026)

São duas conferências diferentes, e as duas são obrigatórias. Só a lista fixa vira vício; só a exploração nunca diz se o que foi corrigido continua de pé.

**1. Lista fixa: o que já corrigimos continua funcionando?**

- Suíte de testes, travas e cenários de `supabase/tests` (sempre com rollback), em toda entrega. Esperado: zero falha.

**2. Exploração: o que ainda não imaginamos?**

- No fim de cada lote, na área alterada, e uma maior no sistema todo depois do Lote 14.
- Tempo e tema definidos antes. O ângulo **muda a cada rodada** e é anotado na tabela abaixo; não repetir o da rodada anterior.
- Ângulos: rotina real de ponta a ponta (estação de monta, compra ao abate com o financeiro); pessoa (peão sem sinal, veterinário, financeiro, dono de várias fazendas); situação ruim (internet caindo, dois usuários no mesmo registro, data passada, estorno com mês fechado); volume (20 mil animais, cinco anos).
- Quem explora **não lê a lista de achados antes**. A comparação vem depois.

**Regras**

- Todo achado novo é corrigido na origem, ganha uma trava que reprova a volta e entra na lista fixa.
- Contar em separado: **voltou** (esperado zero), **novo e grave** (deve cair a cada rodada), **novo e leve** (vira melhoria).
- Grave = grava dado errado, dinheiro errado, falha de segurança ou perda do que a pessoa digitou. Impede publicar.
- Rodada sem nenhum achado: trocar o ângulo e repetir antes de dar por encerrado.
- Simulação não substitui uso: pôr uma ou duas pessoas da fazenda na rotina real por algumas semanas.

| Data       | Lote       | Ângulo                                                                                         | Voltou | Novo e grave | Novo e leve |
| ---------- | ---------- | ---------------------------------------------------------------------------------------------- | ------ | ------------ | ----------- |
| 23/12/2026 | 6          | Peão no curral: celular, sinal caindo e pressa (mais a tela em branco que o usuário mostrou)   | 0      | 5            | 6           |
| 23/12/2026 | 7          | Dono conferindo as contas: compra ao abate com data passada, morte, transferência e estorno    | 0      | 3            | 7           |
| 23/12/2026 | 8          | Contador com o mês fechado: 39 operações depois do fechamento, comparando DRE, banco e estoque | 0      | 3            | 1           |
| 24/12/2026 | 9          | Motorista sem sinal e encarregado da oficina com outra pessoa mexendo na mesma ordem           | 0      | 22           | 10          |
| 24/12/2026 | 10         | Dono de duas fazendas comparando a Frota com o custo do animal, com 20 mil apontamentos        | 0      | 4            | 1           |
| 24/12/2026 | 11         | Quem recebe o relatório sem ter o sistema (banco, contador, fiscal, sócio) e conta quase vazia | 0      | 10           | 2           |
| 24/12/2026 | 12         | Visitante fora do comum: sem JavaScript, 320 px, letra dobrada, teclado, sessão vencida        | 0      | 1            | 10          |
| 24/12/2026 | 13         | Aparelho difícil: Wi-Fi sem internet, celular deitado, 320 px, letra dobrada, tela parada      | 0      | 3            | 5           |
| 24/12/2026 | 14         | Geral: hora de pagar e tema escuro, acesso limitado, ano inteiro da fazenda, dados esquisitos  | 0      | 27           | 18          |
| 24/12/2026 | Banco real | Rotina de ponta a ponta com as 22 mudanças aplicadas, na conta de teste                        | 0      | 0            | 6           |

**Achados da rodada do Lote 6**

Graves, corrigidos (todos com trava automática, menos o 5):

1. Pesagem em massa: "Cancelar", recarregar ou trocar o lote do filtro apagava todos os pesos digitados. Agora ficam guardados no aparelho e voltam (`src/lib/rascunhoPesagem.ts`).
2. Modo Campo fechava a pesagem mesmo quando o servidor recusava parte: a pessoa não via a recusa.
3. Campo de texto livre lia "5.000" como 5 em dinheiro, peso, estoque e medidor (indenização, adiantamento, multa, preço de hedge, limite de compra sem pedido, devolução, requisição, desmama, romaneio). Leitor único: `numeroBr`.
4. Frota sem sinal: com a memória do aparelho cheia, dizia "guardado" e perdia o registro.
5. Frota sem sinal: depois de guardar um abastecimento, o próximo já abria com os mesmos litros e leitura.

Leves, corrigidos:

1. Modo Campo em branco para o administrador do sistema, que não tem fazenda. Agora explica, e todas as telas avisam que nenhum cliente está aberto.
2. Pesagem individual sem sinal esperava 14 segundos e falhava. Agora fica guardada no aparelho.
3. Bezerra recém-nascida aparecia em "Qual matriz pariu?".
4. Animal com baixa à espera de sinal continuava na lista e podia ser baixado de novo.
5. Frota no campo sem sinal abria sem máquinas nem última leitura.

Leve, anotado como melhoria:

1. No Modo Campo, "Voltar" em Nasceu descarta o que foi digitado sem perguntar.

Não testado na tela: frota (o plano da conta ZZ não libera o módulo; coberto por teste automático só no aviso de memória cheia) e o aviso do administrador do sistema (exige a verificação em duas etapas da conta real; coberto por teste automático só no Modo Campo).

**Achados da rodada do Lote 7**

Graves, corrigidos com trava nos cenários:

1. A trava de metas do Lote 6 recusava compra que elevasse o peso médio do lote e congelava lote antigo com meta fora da faixa (defeito criado no Lote 6).
2. Transferência entre fazendas não ficava registrada: na evolução por fazenda, a origem perdia o passado do animal e o estoque não fechava de um mês para o outro.
3. Arrobas por fazenda: a de destino levava todo o ganho que o animal teve na de origem.

Leves, corrigidos:

1. Com o embarque criado e o caminhão ainda na fazenda, o resultado do lote mostrava menos cabeças atuais.
2. Touro morto ou vendido aparecia para escolher na reprodução em lote.
3. Preço por arroba digitado antes do peso se perdia.
4. Números do confinamento com ponto ("1.650 kg/d" se lia mil seiscentos e cinquenta).
5. Aba vazia dizia que a fazenda não tinha animais.

Leves, anotados como melhoria:

1. Desfazer um abate depois de encerrar o curral devolve os animais ao lote, mas o ciclo continua encerrado e não há como reabrir.
2. Animal que sai vivo no meio do ciclo (transferido ou remanejado) deixa o custo no ciclo e não as arrobas que ganhou: o custo da arroba fica um pouco maior.

Conferido com o banco real, depois de aplicar: evolução, indicadores, DRE, romaneio e dossiê do animal. Só com respostas simuladas: fechamento e ficha do curral (a conta ZZ não tem curral). Não testado: gravar uma importação de planilha pela tela. A única transferência entre fazendas já concluída não tem animal vinculado, então não há histórico antigo a recompor.

**Achados da rodada do Lote 8**

Graves, corrigidos com trava em `cenario_lote8_mes_fechado`:

1. O mês contábil fechado não protegia o gado: lançar, desfazer ou mudar a data de uma morte, trocar o valor de compra ou excluir o animal mudava o DRE já entregue. Agora recusa. Animal sem valor de compra (nascido na fazenda) segue livre, porque não entra no resultado.
2. Saída de estoque de mês fechado, estornada depois, sumia do DRE daquele mês. Agora fica no mês dela e o estorno entra no mês em que foi feito.
3. Acerto do frigorífico lançado depois de fechar o mês da baixa tirava o custo dos animais do mês fechado. Agora recusa e pede para reabrir.

Leve, corrigido:

1. Centro de custo e fazenda de um título de mês fechado podiam ser trocados e mudavam o resultado filtrado.

Conferido nas telas em 24/12/2026, com gravação real no tenant ZZ: entrada de estoque com conta a pagar, desfazer a conta do veterinário, desfazer etapa de reforma, devolução com aviso de imposto recolhido e nota com o mês da emissão fechado (mês reaberto no fim). Com respostas simuladas: "Abrir origem" e desistir da liquidação.

Não testado: dois usuários ao mesmo tempo no mesmo registro, volume, e o aviso de entrega que não converte na tela do contrato (o plano do tenant ZZ não inclui contratos; a conta por trás tem teste automático).

Observação para decidir no Lote 14: fora da Bovinocultura, o servidor confere só o módulo do plano, não a tela. Um cliente do Plano Cria não abre Contratos, mas consegue gravar um pela API. Na Bovinocultura já existe a chave `restringir_telas_no_servidor`, desligada de propósito. **Decidido no Lote 14:** continua desligada até o dono escolher ligar.

**Achados da rodada do Lote 9**

O número subiu porque foi a primeira vez que alguém olhou a Frota sem sinal e com duas pessoas ao mesmo tempo. São defeitos antigos, não criados pelo lote.

Graves do motorista, corrigidos com trava:

1. Sinal que cai no meio do "Salvar" perdia ou duplicava abastecimento e apontamento. Agora guarda no aparelho antes de enviar, com o mesmo número de registro, e desiste de esperar em 15 segundos.
2. Aviso de defeito não funcionava sem sinal e podia abrir duas ordens.
3. "Sair" sem sinal não saía: a conta reabria sozinha para o colega. Agora sai de verdade e avisa se há registros guardados.
4. Com sinal fraco, abrir o app jogava para o login, que também não funcionava.
5. Um registro sem permissão segurava todos os que vinham atrás.
6. Ler o QR no meio do preenchimento levava os números para outra máquina.
7. QR de máquina desconhecida pelo aparelho gravava quilômetro como hora e na fazenda errada.
8. Tanque zerado no sistema impedia lançar o abastecimento feito.
9. Recusas sem saída: máquina baixada depois do serviço, checklist reprovado que subia dias depois, correção que não deixava trocar tanque, combustível ou máquina.
10. A tela não mostrava nem deixava escolher o dia.
11. "Novo apontamento" podia gravar por cima de um recusado.

Graves do encarregado, corrigidos com trava:

1. Salvar uma ordem aberta há tempo desfazia peças, custos e conclusão lançados por outra pessoa. Se as peças não carregassem, salvar as apagava.
2. Dava para concluir ordem já concluída ou cancelada.
3. Concluir outra corretiva liberava máquina com freio reprovado.
4. Ajuste do tanque podia baixar o mesmo diesel duas vezes.
5. Toque duplo em Salvar abria duas ordens ou dois abastecimentos. Corrigido no painel lateral, para todos os formulários.
6. Preventiva de antes da troca do medidor deixava a revisão em dia por milhares de horas.
7. Excluir ou reabrir preventiva não devolvia a contagem do plano.
8. Máquina que mudava de fazenda deixava a preventiva na antiga.
9. Fechamento da bomba feito em "todas as fazendas" ficava sem fazenda.

Graves vistos só ao repetir as telas, corrigidos com trava:

1. Campo de número, no sistema inteiro: em aparelho lento, a primeira tecla era apagada ("4.600" virou 0,6).
2. Horas digitadas antes de escolher o caminhão viravam quilômetros.

Leves, corrigidos: operador e máquina do lançamento anterior já preenchidos; aviso falso de "nunca foi enviado"; confirmação de combustível diferente perdida quando o sinal caía; mensagem errada no QR de outra fazenda; leitura do dia do serviço recusada na conclusão; ordem longa concluída ontem fora das "últimas 30 dias".

Leves, anotados como melhoria:

1. O painel mostra 4 máquinas paradas sem dizer que há mais, e falha ao carregar o plano preventivo não aparece.
2. A exportação de ordens não traz a mão de obra própria.
3. Consumo de lubrificante fica falso depois da troca do medidor.
4. O relatório de paradas inclui ordens canceladas e omite parada iniciada antes do período.

Também anotado: mostrar quem lançou cada pendência; máquina reprovada à tarde ainda recusa o trabalho da manhã (o registro fica guardado e sobe quando o gestor libera); ordem já aberta fica na fazenda antiga quando a máquina muda.

Já previstos em outros itens, não contados: pneu reinstalado com 0% de uso (FRO-22), listas cortadas (FRO-39), horas paradas em dobro (FRO-07, Lote 10), Arla na capacidade (FRO-35).

Muda para quem usa: com a saída por inatividade ligada, 30 minutos parado também saem da conta sem sinal, e a pessoa só entra de novo quando houver internet.

Não testado: celular de verdade (o sinal ruim foi simulado no navegador) e gravação da Frota pela tela no banco real.

**Achados da rodada do Lote 10**

Graves, corrigidos, com conferência no cenário do lote:

1. Motorista de caminhão: o sistema multiplicava quilômetros pelo valor da hora (300 km a R$ 25 viravam R$ 7.500).
2. Baixa de máquina com a vida útil vencida usava o valor cheio de compra como valor contábil.
3. Um apontamento em mês fechado impedia salvar o custo de referência da máquina e derrubaria a rotina que completa os custos.
4. A leitura informada ao concluir a ordem de serviço entrava com a data de abertura.

A soma da Frota bateu com a dos animais ao centavo, com máquina de uma fazenda trabalhando no lote da outra.

Importante, **não corrigido** (não é da Frota e já existia): **lentidão com muito volume, no sistema todo.** As regras de acesso de 184 tabelas (344 regras de leitura) chamam `auth_helpers.get_auth_tenant()` e `auth_helpers.is_saas_admin()` a cada linha lida, cerca de 0,2 ms por linha. O custo por lote com 20 mil apontamentos levou 12 s, e o banco corta em 8 s. Correção: pôr as duas chamadas dentro de `(SELECT ...)`, para calcular uma vez por consulta, sem mudar quem vê o quê. Mexe na regra de acesso de quase todas as tabelas: fazer em entrega própria, comparando antes e depois o que cada perfil enxerga, com OK do dono. O ensaio não foi feito.

Não testado: gravação da Frota pela tela no banco real (o plano do tenant ZZ não inclui o módulo).

**Achados da rodada do Lote 11**

Graves, corrigidos com trava:

1. Animal em quarentena e em carência saía na ficha como "LIBERADO, Sem Restrições".
2. Se a consulta de carência falhasse, a ficha afirmava "Sem carência sanitária".
3. O painel descontava duas vezes a parte já paga de um título em aberto.
4. Fluxo de Caixa: o fôlego mudava conforme o período escolhido, e os cartões eram sempre do mês atual.
5. Inventário do Rebanho com filtro mostrava o total errado e podia cortar a planilha sem avisar.
6. Relatórios de fechamento, inclusive o extrato por conta, paravam em mil linhas sem avisar. O DRE também, em períodos de vários anos.
7. DRE em PDF saía incompleto (sem depreciação nem variação do rebanho) sem dizer.
8. DRE, Fluxo de Caixa e Desmama diziam "Sem filtro de período" quando usavam um período padrão.
9. Valor negativo virava texto na planilha, e o arquivo não dizia fazenda, período nem data.
10. Listas com muitas linhas na mesma data repetiam e pulavam registros entre páginas (auditoria, títulos, pesagens, pastos, reprodução, compras, estoque, faturas).

Leves:

1. Evolução do Rebanho usa a categoria de hoje para datas passadas. Agora avisa.
2. Mortalidade do painel usava a data do cadastro no lugar da data de entrada.

Corrigidos na mesma passada: a auditoria separava os dias três horas fora de Brasília; financiamento com parcela paga em parte mostrava saldo devedor maior; Resultado por Lote Vendido não avisava quando não há custo lançado.

**Achados da rodada do Lote 12**

Grave, corrigido com trava:

1. Área e lotação do pasto apareciam cem vezes maiores (erro criado no Lote 11). A correção foi enviada ao pedido 34.

Leves, corrigidos:

1. A ficha do animal tinha 965 px de largura num celular de 390.
2. O cartão de lote cortava ícones, avisos e "dias restantes".
3. No fechamento de confinamento, a coluna "Custo por @" ficava escondida.
4. Números com ponto no lugar da vírgula em lotes, ficha do animal, avisos de pasto e pesagem em massa. Restam 87 linhas em outras telas: corrigir no Lote 14 (o teste `numeroNaTela` impede que aumentem).
5. "MOVIMENTACAO" sem acento na linha do tempo do animal.
6. A pergunta sobre GTA dizia que todo embarque em carência é bloqueado; na venda de animal vivo o sistema avisa.
7. O ícone da aba e do aplicativo instalado era um raio roxo genérico, não a marca do Tauze.
8. Login e cadastro: botão de ver a senha sem nome e fora do teclado, e verde com pouco contraste no tema claro.
9. A página atual abria escura e virava clara no meio do carregamento.
10. O login ficava em branco até o código chegar.

Também mudou: o aplicativo só é guardado no aparelho de quem entra (antes, qualquer visita baixava cerca de 10 MB). Conferido que o Modo Campo continua abrindo sem internet depois do login.

**Achados da rodada do Lote 13**

Graves, corrigidos com trava:

1. A lista de animais do Modo Campo e a de mudar de pasto buscavam em laço, sem parar, com a tela aberta: gastava bateria e internet e a tela ficava em "Carregando". O filtro de fazenda mudava a cada desenho da tela (`useFarmFilter`). As 67 telas do menu foram conferidas paradas: nenhuma outra busca em laço.
2. Com Wi-Fi ligado e sem internet, "Morreu" passava de 35 s em "Carregando animais". Agora abre a cópia do aparelho em menos de 1 s (`lerComSinal`).
3. Na compra, peso "1.200" era lido como 1,2 kg (erro criado neste lote, antes de publicar).

Leves, corrigidos:

1. Com o celular deitado, a folha "Lançar" passava por baixo do cabeçalho.
2. O Modo Campo sobrava 4 px para o lado em tela de 320 px.
3. "19 animalis", "Salvar 1 Pesagens" e data 2026-12-24 nas mensagens de pesagem.
4. "ZZ FAZENDA - null" na escolha da empresa da conta bancária.
5. A busca rápida não achava "morreu", "vacina" nem "parto".

**Achados da rodada do Lote 14 (conferência geral)**

Quatro ângulos novos: cliente na hora de pagar e tema escuro; funcionário com acesso limitado; um ano inteiro de fazenda; dados esquisitos. Nada do que já tinha sido corrigido voltou. Os achados são defeitos antigos, em lugares que ninguém tinha olhado.

Graves, corrigidos com trava:

1. **Pagamento e tema escuro (5):** telas de cobrança e bloqueio sem estilo; botões do convite invisíveis; datas um dia antes em 8 telas (`dataSemFuso`); texto ilegível no tema escuro em mais de 120 pontos (`corDoTema`); pedido já faturado podia ser reduzido.
2. **Acesso (7):** perfil limitado conseguia conceder mais do que tem, alterar custo, ler ou gravar fora das suas fazendas, e quem saiu da empresa ainda era aceito em parte das consultas. Cenário `cenario_lote14_acesso_limitado`: 22 conferências.
3. **Ano inteiro (7):** venda contava o ganho duas vezes no resultado econômico; carência conferida na data de hoje, não na do embarque; sêmen sumia do custo quando havia hormônio; devolução ao fornecedor distorcia a posição de estoque; mês fechado só na origem não travava a transferência; embarque antes do último registro; estadia no lote contada desde a compra. Cenário `cenario_lote14_ano_da_fazenda`: 15 conferências.
4. **Dados esquisitos (8):** "10.000" lido como 10 em cerca de 300 campos (`campoDeNumero`); a sessão de curral não deixava digitar peso nem manejo; brinco reaproveitado levava ao animal vendido, no curral, na mãe, no pai e na matriz (`animalPorBrinco`); "0.500" virava 500 no saldo inicial e na importação; polegada (14") engolia linhas da planilha; limite "5.000" virava 5.

Leves, corrigidos (18): setas enganosas na assinatura, vencimento "15/01/27" em 1927, link quebrado da desmama, busca com vírgula, nomes repetidos no saldo inicial, números crus com ponto, nome longo estourando o painel de estoque, etiqueta da máquina sem "&", e outros.

**Rotina depois de aplicar as 22 mudanças no banco real (24/12/2026)**

- Aplicadas uma a uma, sem cliente ativo. Dados alterados: 17 animais de clientes (data de pesagem sem pesagem) e 5 máquinas (vida útil "5" de fábrica virou "padrão do tipo"; 3 são de clientes). Os valores anteriores e as regras antigas estão nos arquivos `volta-*-2026-12-24.json.local`, na raiz do projeto, só neste computador.
- Os 21 cenários passaram sobre o banco atualizado.
- Rotina feita pelas telas novas: entrada de estoque com conta a pagar, nota de compra, despesa, pagamento parcial, transferência, pesagem, vermífugo, dieta, trato, toque, morte, embarque, chegada, acerto e recebimento. Conferidos: custo médio, estoque, saldos, DRE, fluxo e evolução do rebanho.
- As três mudanças que esperavam a publicação (`20270429100000`, `20270504130000` e `20270504250000`) foram aplicadas no mesmo dia, com autorização do dono. Depois delas: compra nova fica "A chegar"; a chegada sem GTA pede justificativa; com GTA ou justificativa os animais entram no rebanho. As funções de exportação dos dados e de convite também foram publicadas.
- Seis achados leves, corrigidos: quantidade com ponto em cerca de 60 lugares (trava `quantidadeNaTela`; no Lote 14 só parte tinha sido corrigida), saldo com 16 zeros na recusa de estoque (trava `estoqueErros`), total "R$ 0,00" na saída de estoque, preço da arroba com um decimal, "pesagems" e o aviso "não pode ser desfeita" na chegada, que pode.

- Mais 30 números sem vírgula achados e corrigidos na mesma noite; a trava `quantidadeNaTela` passou a olhar a unidade, não o nome do campo. O histórico por tipo de defeito está em `docs/manual/19-registro-de-testes.md`.

**Regra nova para ensaiar no banco:** um ensaio por vez, nunca junto com a abertura das telas, sempre com `BEGIN` e `ROLLBACK` e conferindo antes se há cliente ativo. Quem explora em paralelo usa pasta própria: nesta rodada um ensaio rodou uma vez sem essa conferência, porque dois scripts dividiam a mesma pasta. Conferido depois: nada ficou gravado.

## Ordem e paralelismo

1. Lotes **1 a 5**, mais D-01: mínimo para vender.
2. Lotes **6 a 9**: confiança no dia a dia.
3. Lotes **10 a 14**: diferencial.

Podem rodar ao mesmo tempo, em pastas de trabalho separadas: **1 + 3 + 5** e **4 + 9**. Não rodar juntos **1 e 8** (funções do financeiro), **6 e 13** (formulários) nem **3 e 7** (rebanho).
