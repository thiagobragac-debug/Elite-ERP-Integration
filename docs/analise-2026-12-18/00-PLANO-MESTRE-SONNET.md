# Plano mestre de implementação (executor: Sonnet) — 2026-12-18

Fonte: 7 relatórios nesta pasta (01..07). Cada achado tem ID, evidência arquivo:linha, regra exata e critério de aceite no relatório de origem.
Análise feita só por leitura de código, sem histórico. NENHUM achado foi validado ao vivo ainda (ver Fase 0).

## Como o Sonnet deve trabalhar (economia de tokens)
1. Uma tarefa por sessão/commit. Ler SOMENTE a seção do ID no relatório (use `grep -n "^### <ID>" arquivo`), não o relatório inteiro.
2. Antes de corrigir, CONFIRMAR o achado (grep/leitura do código; se marcado [verificar no banco], rodar a consulta indicada). Se refutado, anotar na coluna Status e seguir.
3. Funções SQL: a definição viva é a ÚLTIMA migration que a redefine; criar migration nova (nunca editar antiga, nunca `db push`; entregar SQL ao dono para aplicar).
4. Servidor é a fonte da regra; UI só reflete. Teste (vitest) por regra nova. Rodar `npm run type-check` e testes do módulo.
5. Commit pequeno por ID, em git worktree isolado (lint-staged já reverteu árvore compartilhada).

## Fase 0 — Verificações (barato, antes de codar)
| Item | Como verificar |
|---|---|
| BOV-A-01 trigger de peso duplicado | **Provável falso positivo**: `trigger_update_animal_peso` é dropado em 20260628000005 e nunca recriado. Conferir no banco: `select tgname from pg_trigger where tgrelid='public.pesagens'::regclass and not tgisinternal;` |
| `max_rows` do PostgREST (BOV-B-11, FRO-18) | checar config do projeto Supabase; se 1000, paginar |
| EST-21, EST-33, RLS `frota_operadores` | ler código/policy indicada |
| Funções vivas x repo (BOV-B) | `scripts/comparar-funcoes-repo-banco.cjs` |
| Teste ao vivo dos P1 | roteiro abaixo |

Roteiro ao vivo (fazenda de teste, dados descartáveis ZZ*): compra de animais → lote → pesagem → confinamento/trato → sanidade c/ carência → romaneio → venda → contas a receber → DRE. Conferir custo/@, estoque e financeiro em cada passo.

## Fase 1 — P0/P1 que afetam promessa, dinheiro ou segurança
| Ordem | IDs | Tema | Relatório |
|---|---|---|---|
| 1.1 | LAN-01, 02, 05, 14, 16 | Landing: remover promessa RFID/IA falsa, form de lead fora do FAQ, âncoras, links, ícones | 07 |
| 1.2 | LAN-03, 04 | Termos/Política (jurídico em paralelo, dono); PostHog só após consentimento | 07 |
| 1.3 | ADM-01, 02, 03 | MFA/IP/sessão no servidor, bloqueio de login no servidor, CAPTCHA+unicidade documento no cadastro | 06 |
| 1.4 | BOV-A-04 | Trigger no servidor: finalizar/arquivar/excluir lote com permissão e sem animais | 01 |
| 1.5 | EST-01, 02, 15, 16 | Controle interno de compras/estoque (solicitação aprovada imutável, segregação, aprovação de ajuste e compra sem NF) | 03 |
| 1.6 | BOV-A-02, 03; FRO-06, 07, 08 | Rendimento de carcaça por fazenda único; custo/@ só engorda; saldo de caixa por fazenda e sem contas encerradas | 01, 05 |
| 1.7 | BOV-A-06 | Encerrar ciclo de confinamento baixa animais e liga ao romaneio | 01 |
| 1.8 | FIN-02, 03, 04, 05, 06 | Funrural no LCDPR (validar com contador), comissão em romaneio, regras do contrato no acerto, alçada no pagamento, soma de parcelas | 04 |
| 1.9 | FRO-01, 02, 03 | Custo da frota correto; apontamento grava lote/pasto; custo de maquinário chega ao lote | 05 |
| 1.10 | BOV-B-01, 02, 11, 16 | IATF baixa sêmen/touro/partida; lote reprodutivo; paginação; plausibilidade de trato (CMS %PV) | 02 |
| 1.11 | EST-03..08, 09, 10, 17, 18 | Cotação/pedido/recebimento físico/devolução; números do dashboard de compras; reposição | 03 |
| 1.12 | BOV-A-05 | Conversão alimentar e CMS calculados | 01 |

## Fase 2 — P2 (qualidade, regras finas)
Ordem por relatório: 06 (ADM-04..14), 03 (EST-11..14,19+), 02 (BOV-B-03..10,12..15), 01 (BOV-A-07..14), 04 (FIN-07..16), 05 (FRO-09..21), 07 (LAN-06..22).

## Fase 3 — Produto para vender (diferenciais)
Priorizar das seções "Ideias de produto": briefing semanal por WhatsApp; recebimento de compra no celular; estação de monta guiada + custo por prenhez; formulação de dieta com exigências/adaptação; calendário sanitário por UF + receituário PDF; importação de planilhas (parceiros, produtos, títulos); painel do dono (controle interno); selo de rastreabilidade PDF/QR; alertas push/WhatsApp por permissão.
Dependência externa (decisão do dono): emissão de NF-e/NFP-e (FIN-01, provedor + certificado), licença de dados CEPEA/B3 (FRO-21), texto jurídico (LAN-03).

## Critério de pronto de cada tarefa
Regra no servidor + teste automatizado + critério de aceite do relatório atendido + `type-check` verde + commit isolado. Status: ☐ (preencher aqui conforme avança).

## Validação ao vivo — 2026-12-18 (tenant de teste ZZ, localhost:5180)
Confirmados: LAN-01 (RFID), LAN-05 (âncora "modulos" cai no simulador), H1/title genéricos, sem canonical, og:image relativo; WhatsApp da landing aponta p/ 5511999999999 (número de exemplo — NOVO, checar se vem de config); ADM-03 (cadastro sem CAPTCHA); BOV-A-08 (meta de abate fixa em 480 kg na pesagem); dashboard com rendimento fixo 52% (FRO-07).
Novos: (a) após /cadastro o app já pede reaceite dos termos 2026-12-14; (b) cadastro de animal/lote exige escolher "Fazenda" mesmo com 1 só — pré-selecionar; (c) 1ª pesagem mostra "+380 kg Ganho de Peso" (sem pesagem anterior); (d) texto "pronto para o frigorífico em . (Previsto…)" com lacuna; (e) lista de animais mostra "Mostrando - de"; (f) dashboard: "Custo da @ produzida (90 dias)" mostra R$ 0,00 enquanto os demais mostram "---" (deveria ser "---").
Funcionam: validação de campos obrigatórios; trava de peso improvável (3800 kg exige confirmação); GMD 1,43 kg/dia correto (30 kg/21 d) e igual no painel; categoria automática por idade.
Ainda NÃO validado ao vivo: compra de animais, confinamento, sanidade/carência, romaneio, venda, financeiro/DRE, e achados que dependem de usuário com perfil restrito.

### Validação ao vivo — fluxo do gado (continuação, 2026-12-18)
Percorrido: depósito → insumo c/ carência 28 d e saldo inicial → registro sanitário → bloqueio no romaneio → 2º animal → romaneio (RM-2026-0001) → saída → chegada/conclusão → acerto → contas a receber → DRE.
**Funcionam e batem:** saldo inicial (100 un a R$ 12 = R$ 1.200, custo médio R$ 12); baixa/preview de estoque na sanidade (100→99); carência bloqueia o animal no romaneio ("Adicionar todos" recusa); acerto 250 kg carcaça = 16,67 @ × R$ 330 = R$ 5.500; rendimento real 52,08%; Funrural 1,5% = R$ 82,50; líquido R$ 5.417,50; título no contas a receber com vencimento 17/01/2027; DRE com receita bruta 5.500, dedução 82,50, líquida 5.417,50, Funrural separado.
**Novos achados (IDs LIVE-nn):**
- LIVE-01 (P1) Animal cadastrado por idade recebe "data de entrada" = data de nascimento estimada. O peso de entrada é gravado nessa data antiga (romaneio avisa "pesado há mais de 60 dias" para animal cadastrado hoje) e o DRE gera "variação do valor do rebanho" mês a mês desde jan/26 para um tenant criado hoje. Regra: entrada = data de hoje (ou a informada); nascimento só para idade.
- LIVE-02 (P1) Margem de 99,8%: animal nascido/cadastrado sem custo vendido com custo zero; o DRE não apropria custo de produção (sanidade, nutrição) ao animal vendido. Avisar "animal sem custo" no acerto e permitir custo de formação.
- LIVE-03 (P1) Registro sanitário vem com tipo padrão "Vacina": antibiótico lançado sem trocar o tipo contou como vacina ("Cobertura sanitária 100%", "Vacinados nos últimos 12 meses"). Deduzir o tipo pela categoria/classe do produto ou obrigar escolha.
- LIVE-04 (P2) Carência: card mostra "BLOQUEADO (29d)" com "Bloqueado até 15/01/2027" para carência de 28 d (contagem inclusiva diverge do prazo digitado) — alinhar texto/regra (liga a BOV-B-12).
- LIVE-05 (P2) Console: erro React "Cannot update a component while rendering a different component" em RomaneioEmbarqueModal ao "Adicionar todos"; toast duplicado; botão diz "Adicionar todos (1)" contando animal em carência.
- LIVE-06 (P2) Contas a receber: coluna "Valor bruto" mostra o líquido (R$ 5.417,50).
- LIVE-07 (P2) Cartão do insumo diz "Loc: Almoxarifado Geral" mas o depósito escolhido foi "ZZ Almoxarifado"; cartão "Capital imobilizado" não atualiza após salvar (só após recarregar).
- LIVE-08 (P3) "Custo por cabeça (mês)" na sanidade mostra R$ 13,17 (por UA) para aplicação de R$ 12,00 em 1 cabeça — rótulo ambíguo.
- LIVE-09 (P3) Lista de animais/sanidade mostra "Mostrando - de" sem números.
Ainda não validado: compra de animais, confinamento/trato, estorno do romaneio, conciliação, LCDPR, alçadas e perfis restritos.

### Validação ao vivo — compra, confinamento, estorno, recebimento e LCDPR (2026-12-18)
**Funcionam e batem:** compra de 10 cab. (3.300 kg, R$ 295/@ viva = 110 @ = R$ 32.450; R$ 3.245/cab) gerou 10 fichas provisórias + título no Contas a Pagar (R$ 32.450, venc. 17/01/2027, parceiro e categoria corretos); chegada recalcula a quebra descontando o animal morto (2.850 kg vs 2.970 esperados = 4,04%, 120 kg), baixa o morto e absorve o custo nos 9 vivos; painel passou a 10 cab. e custo da @ em estoque R$ 287,21 (confere com o ponderado); estorno do romaneio exige motivo, devolve animal a "Em trânsito" e remove o título; baixa do título atualizou saldo da conta (10.000 → 15.417,50); LCDPR importou 1 lançamento e "O livro está igual ao Financeiro".
**Achados (LIVE-nn):**
- LIVE-10 (P1) Confinamento: ciclo iniciado com lote SEM animais mostra "Animais confinados: 9" e "9 cab. (0 entraram)" — o KPI usa a capacidade digitada, não os animais. Exigir associação dos animais (ou "mover animais do lote/compra") e contar só animais reais. Liga a BOV-A-06/14.
- LIVE-11 (P1) FIN-02 CONFIRMADO ao vivo: LCDPR lançou a receita pelo LÍQUIDO (R$ 5.417,50); o Funrural retido (R$ 82,50) não aparece no livro (receita deveria ser bruta R$ 5.500 e a retenção, despesa/dedução, conforme orientação do contador).
- LIVE-12 (P2) LCDPR ignora o código do banco informado na conta (001) e grava "999 (numerário em trânsito)".
- LIVE-13 (P2) Plano de contas inicial vem sem "natureza LCDPR" em "Venda de Animais": todo tenant novo recebe aviso e lançamentos saem com natureza padrão. Semear naturezas padrão (pecuária) no onboarding.
- LIVE-14 (P2) Compra de animais aceita sem nº NF-e e sem GTA; botão "Importação por planilha ainda não disponível" exposto ao usuário; forma de pagamento aparece como BOLETO sem ter sido escolhida. Compra por "fichas provisórias" depende de "Identificar animais" depois — conferir se há alerta de pendência.
- LIVE-15 (P2) Estorno do romaneio APAGA o título a receber (não cancela): trilha só no motivo do estorno. Preferir cancelar com histórico. Toast "1 animal ficou sem lote (o lote de origem não existe mais)" é confuso para animal que nunca teve lote.
- LIVE-16 (P3) Contas a receber, após receber o único título, mostra "Nenhum recebível cadastrado — você ainda não registrou…" (mensagem de estado vazio errada: há título recebido); conta bancária mostra "ZZ FAZENDA… - null" quando a empresa não tem CNPJ.
**Ainda NÃO validado:** nutrição/trato, conciliação bancária (arquivo OFX), alçadas e perfis restritos (precisa 2º usuário por convite de e-mail), compra → "Identificar animais".

### Validação ao vivo — usuário restrito "Capataz / Vaqueiro" (2026-12-18)
Usuário `zzvaqueiro1218@sharklasers.com` (perfil de fábrica "Capataz / Vaqueiro", convite por e-mail → /definir-senha funcionou). Home personalizada: sem atalho de financeiro, KPIs de campo.
**Funciona (UI):** rotas /financeiro/*, /admin/*, /vendas/* mostram "Acesso Restrito … fale com o administrador".
**Falha de servidor (LIVE-17, P1 — segurança):** com a sessão desse usuário, via API do app, `select` retornou dados financeiros que o perfil "não vê": `contas_pagar` (1 linha: valor R$ 32.450, vencimento, fornecedor), `contas_receber` (1 linha: R$ 5.417,50), `lotes_compra` (preço/@ e valor total da compra), `romaneios`, `parceiros`. Bloqueadas corretamente: `contas_bancarias`, `titulos_baixas`, `lcdpr_lancamentos`. Corrigir: policies SELECT de contas_pagar/contas_receber (e parceiros/lotes_compra valores) por `fn_pode_modulo('financeiro','read')`; manter leitura mínima só onde o módulo de bovinocultura precisa (via view sem valores).
**Não executado:** tentativas de ESCRITA pela API (insert em contas_pagar, update de status de lote/`lote_finalizar`, baixa) foram barradas pelo classificador do ambiente ao tocar o banco real. Roteiro para o dono rodar logado como o vaqueiro (console do navegador em localhost): 
`const {supabase}=await import('/src/lib/supabase.ts'); await supabase.from('lotes').update({status:'FINALIZADO'}).eq('id','<id do lote ZZ>').select()` (espera erro de permissão — BOV-A-04 diz que passa); idem `insert` em `contas_pagar` e `rpc` de baixa.
**Pendente:** nutrição/trato, conciliação OFX.

### Validação ao vivo — Nutrição/Trato e Conciliação OFX (2026-12-18)
**Funciona:** dieta salva (custo MS R$1,36/kg = 1,20÷0,88 correto); trato por animal baixa estoque (5000→4980 kg), grava saída no kardex ("Trato Animal [Dieta…]"), `tratos`.valor_total=24 e `custos_animal` apropria R$24 ao animal; trava "Operação Bloqueada" quando unidade não converte p/ kg. Conciliação: import OFX (3 lançamentos), sugestão automática correta, reimport não duplica ("3 já importados"), confirmar par não altera saldo, "lançar direto" (tarifa) cria lançamento pago e saldo do sistema cai 89,90.
**Achados novos:**
- LIVE-18 (P1 usabilidade): campo Unidade do insumo é combo; digitar "kg" não vale e grava "un" silenciosamente. Ração em "un" sem "peso por un" bloqueia dieta/trato, e a unidade fica travada após o estoque inicial (só contorna com "Peso por un = 1"). Corrigir: validar unidade no cadastro, padrão "kg" para categoria Rações/Suplementos, aviso ao salvar.
- LIVE-19: dieta no cadastro mostra "1 insumo sem MS no cadastro" mesmo com MS=88 salva no insumo (item sem vínculo/ref); PB/NDT da dieta não se preenchem sozinhos apesar do texto "calcula sozinha"; custo estimado R$0,00 até vincular o produto.
- LIVE-20: lista de dietas no Lançar Trato só aparece depois de digitar; "Carregar todos os lotes" ignora lote sem animais (correto) mas lote ZZ ficou sem animais porque a compra/identificação não associa a lote — fluxo compra→lote exige passo manual.
- LIVE-21: conciliação "lançar direto" cria lançamento "Sem categoria" por padrão (DRE/LCDPR sem natureza).

---

## Validação ao vivo — Estoque, Compras, Vendas, Financeiro, varredura geral (LIVE-22..36)

Tenant ZZ, localhost:5180, admin. Tudo mantido (não purgar).

### Funcionou (ciclo integrado confere nos números)
- Compras: NF de entrada vinculada à OC → estoque milho 4.980 → 6.980; custo médio 1,20; conta a pagar R$ 2.400 (NF 12345); OC vira `received`.
- Vendas: pedido PV-0001 (500 un × R$ 1,80 = R$ 900) → "Faturar" abre NF de saída → exige depósito de saída → estoque 6.980 → 6.480; título R$ 900; pedido `delivered`.
- Contratos: total 200 @ × R$ 330 = R$ 66.000 correto; alçada (corte R$ 50 mil) manda o 2º contrato para "AGUARDA APROVAÇÃO".
- Financeiro: fluxo de caixa (saldo 15.327,60), contas a pagar (2 títulos abertos 34.850), adiantamentos e crédito rural carregam vazios sem erro; DRE bate (Funrural 1,5% de 5.500 = 82,50; CPV 600; insumos 24 ração + 12 medicamento).
- Varredura: 22 rotas de Frota, Mercado, Relatórios, Admin, Financeiro e Bovinocultura carregam sem erro.

### Achados novos
| ID | Sev | Achado | Correção sugerida |
|---|---|---|---|
| LIVE-22 | P2 | Unificação por CNPJ no cadastro de parceiro sobrescreve o nome do existente em silêncio ("Parceiro unificado!") | Confirmar antes e mostrar o que muda |
| LIVE-23 | P2 | "Contratar fornecedor" fecha a cotação mas não gera pedido de compra; solicitação segue "approved"; dropdown "Origem (Cotação)" do pedido não lista a cotação fechada | Gerar OC pré-preenchida ao contratar e baixar a solicitação |
| LIVE-24 | P1 | Inventário "aguardando aprovação" não tem Excluir; com 1 só admin (quem contou não aprova) o depósito fica TRAVADO. Saída: Devolver (exige motivo) → Excluir | Permitir cancelar inventário pelo criador, ou liberar o lock |
| LIVE-25 | P2 | Pedido de compra aparece "FATURADO" sem conta a pagar nem nota; natureza padrão "Compra para Industrialização" para ração; nº da OC manual; NF não herda depósito do pedido | Status só muda com a NF; natureza por categoria; auto-numeração; herdar depósito |
| LIVE-26 | P1 | Toque/palpação salvo com 0 dia de gestação some em silêncio (sem registro nem toast) | Mostrar o motivo ou salvar com aviso |
| LIVE-27 | P2 | Lote de identificação com brinco duplicado falha inteiro com "Não foi possível identificar os animais." sem dizer o motivo; animal morto aparece na lista; manejo em massa dá msg parcial confusa ("10 entrou, 10 ficou pendente") | Mensagem com o brinco repetido; filtrar mortos |
| LIVE-28 | P2 | Confinamento: KPI "Diária R$/cab/dia ---" apesar de trato registrado (trato por animal, não por lote); "10 cab. (0 entraram)"; curral cap. 9 com 10 animais | Ratear custo de trato individual no KPI do lote; validar capacidade |
| LIVE-29 | P3 | Estoque: "Giro 0.0x" apesar de consumo; dashboard mostra "20 un" para kg; botões só-ícone sem aria-label (remover linha da cotação); acurácia 99,7% sem base clara; sparkline com data 17/12 em 18/12 | Ajustes de rótulo e a11y |
| LIVE-30 | P2 | Venda: produto com `is_sellable=true` só aparecia no pedido depois de recarregar a página (cache de lista de produtos) | Invalidar cache ao salvar item |
| LIVE-31 | P2 | Pedido de venda: o modal guarda rascunho do cliente entre aberturas e o campo de produto só lista após digitar | Limpar rascunho ao salvar/cancelar; listar opções ao focar |
| LIVE-32 | P2 | DRE do tenant novo mostra "Variação do valor do rebanho" com valores de jan–set/26 (tenant criado hoje) | Limitar a meses com rebanho/dado real |
| LIVE-33 | P3 | DRE: coluna "% da receita" usa a líquida como base (bruta mostra 101,3%) | Usar a bruta como base ou rotular |
| LIVE-34 | P3 | DRE: despesa da tarifa bancária (R$ 89,90, lançada pela conciliação) fica "Sem categoria" | Sugerir categoria "Tarifas bancárias" na conciliação |
| LIVE-35 | P2 | Fluxo de caixa: "Fôlego de caixa 170,5 meses" e "Folgado" ignoram o título de R$ 32.450 a vencer; projeção semanal já mostra saldo negativo em 11/01 | Calcular o fôlego com saídas previstas |
| LIVE-36 | P2 | Dashboard do rebanho: GMD 1,429 kg/dia calculado com 1 animal (amostra 1 em 11) apresentado como "Performance global" | Mostrar tamanho da amostra de forma visível e esconder abaixo de N |

### Não validado (honesto)
- Escritas do usuário restrito (Capataz/Vaqueiro) por API: o classificador bloqueia; ficou o roteiro no relatório LIVE-17.
- Mobile real, XLSX/PDF de exportação, emissão SEFAZ (não existe), push do navegador, Stripe/Pagar.me/Asaas (checkout), landing em produção.
- Sanidade em lote, desmame, parto, protocolos (assistente), pasto/lotação com dados, Frota/Mercado com dados (só carregamento das telas), Intelligence/Copilot.

---

## Rodada 3 — pendências validadas (LIVE-37..46)

### Funcionou
- **Sanidade em lote (Sessão de curral):** leitura de brinco, brinco inexistente recusado ("não encontrado"), dose sem conversão ("2 ml" p/ produto em "un") bloqueada com mensagem clara; com "1 un" baixou o estoque 99→97 e encerrou "2 animal(is)".
- **Parto:** cria bezerro `BZ-ZZ-V01-26` (macho, 32 kg, vinculado à mãe) e promove a mãe Novilha → Vaca.
- **Protocolos (assistente 5 passos):** lote só de machos resulta em 0 selecionados; servidor recusa fêmea parida há <30 dias ("Paridas há menos de 30 dias: ZZ-V01").
- **Exportações:** CSV dos relatórios (4 de Vendas), XLSX real (OOXML, 12 animais) e PDF (120 KB) da lista de animais.
- **Mobile 375×812:** sem rolagem horizontal em painel, animais, pesagem, sanidade, pagar e insumos; KPIs empilham.
- **Landing (127.0.0.1, sem sessão):** carrega no mobile, links internos 200, 4 planos (R$ 197/397/697/1.297) + trial 14 dias.

### Achados novos
| ID | Sev | Achado | Correção sugerida |
|---|---|---|---|
| LIVE-37 | P1 | Parto aceito 0 dia após a IATF, com matriz não prenha: só um aviso amarelo; cria bezerro e muda a categoria da mãe | Bloquear (ou exigir justificativa) parto sem prenhez confirmada e sem gestação mínima (~250 d) |
| LIVE-38 | P3 | Desmama com data igual ao nascimento: erro "não pode ser antes do nascimento" (mensagem errada) e sem peso na coluna mesmo com peso de nascimento 32 kg | Texto correto; mostrar peso atual |
| LIVE-39 | P2 | Assistente de protocolo só recusa vaca recém-parida no último clique ("Iniciar"); lote só de machos zera sem explicar | Validar ao selecionar e explicar o motivo |
| LIVE-40 | P1 (credibilidade SaaS) | **Tauze Copilot é um stub**: qualquer pergunta responde "Entendi! Processando… Em breve trarei resultados" (setTimeout fixo em `GlobalCopilot.tsx:109-114`) e a tela promete "Inteligência de Mercado conectada" | Ligar a uma função real ou esconder o botão até existir |
| LIVE-41 | P3 | "Download Direto Excel" dos relatórios entrega CSV, não XLSX | Renomear para CSV ou gerar XLSX |
| LIVE-42 | P2 | Assinatura em trial: "Animais — Sem limite", "Módulos ativos 11 de 10", usuários 2/5 e armazenamento 10 GB, mas o plano Cria da vitrine é 2 usuários/500 cab./5 GB | Alinhar limites do trial aos do plano e corrigir o contador de módulos |
| LIVE-43 | P3 | Sessão de curral lista "ZZ MILHO GRAO" como produto sanitário | Filtrar por categoria medicamento/vacina |
| LIVE-44 | P3 | Rota `/bovinocultura/animais` e `/rebanho` redirecionam em silêncio para o painel (a real é `/animal`) | Redirecionar para a tela certa ou 404 |
| LIVE-45 | P3 | Landing logada fora: 2 erros 401 no console ao carregar | Evitar chamada autenticada na landing |
| LIVE-46 | — | Download de PDF abre diálogo de salvar do sistema (não deu para salvar/abrir o arquivo no teste) | Conferir o conteúdo do PDF manualmente |

### Continua NÃO validado
- **Checkout Stripe/Pagar.me/Asaas:** não cobrei. O código tem guarda sandbox×produção, mas não consegui confirmar o modo dos gateways do projeto (função de saúde exige admin da plataforma → 403) e já houve cobrança de teste em conta de produção. Precisa da sua confirmação do modo (ver relatório final).
- **Escritas do vaqueiro:** classificador bloqueia; roteiro seguro pronto em `08-roteiro-escritas-vaqueiro.md` (UPDATE sem efeito, nada é apagado).
- Mobile em aparelho real (só emulação), conteúdo do PDF/XLSX aberto, assistente de protocolo até a criação (bloqueado pela regra dos 30 d; falta testar com fêmea vazia e diagnóstico).

---

## Rodada 4 — Checkout em sandbox (confirmado pelo dono: gateways em sandbox)

Tenant ZZ, localhost:5180, Plano Recria R$ 397. CPF/telefone/cartão de teste.

### Funcionou
- Dados de cobrança salvos; `saas-change-plan` faz *dry run* e mostra "Assinar o Plano Recria — R$ 397, vale quando o pagamento for confirmado" com campo de cupom.
- **Pix → Asaas sandbox** (`pix-h.asaas.com`): fatura criada, QR + copia-e-cola exibidos, fatura `pendente`, vencimento +3 dias.
- **Cartão → Pagar.me teste** (`pk_test_`): formulário próprio (sem sair do sistema), cartão de teste aceito, assinatura criada (`sub_…`), fatura `pendente` "aguardando pagamento".
- A fatura da tentativa que falhou foi cancelada sozinha (sem lixo ativo no Asaas).

### Achados
| ID | Sev | Achado | Correção |
|---|---|---|---|
| LIVE-47 | ~~P1~~ falso alarme (verificado depois) | Celular inválido é recusado pelo gateway (502 "O celular informado é inválido") e a tela **não mostra erro**: o modal só fecha | Validar celular/CPF antes e exibir a mensagem do gateway |
| LIVE-48 | ~~P2~~ falso alarme (verificado depois) | O bloco "Dados de cobrança" some após salvar o CPF (vira só "CPF/CNPJ informado" recolhido); corrigir o celular exige achar o botão recolhido | Manter editável com botão "Editar" |
| LIVE-49 | P1 | Pagamento de cartão ficou `pendente` por mais de 2 min e o plano não mudou: sem webhook confirmando (ou webhook do Pagar.me aponta para outro projeto) e o tenant não tem como sincronizar (`saas-sync-recorrencia` e `saas-gateway-health` respondem 403 "só administração da plataforma") | Registrar o webhook do Pagar.me/Asaas no `saas-webhook-receiver` deste projeto e exibir "aguardando confirmação" com botão "Verificar pagamento" |
| LIVE-50 | P2 | Dois gateways por forma de pagamento (Pix/boleto = Asaas; cartão = Pagar.me) obrigam dois webhooks e duas conciliações | Documentar ou unificar |

### Pendente
- Confirmar a baixa: precisa do painel do Pagar.me/Asaas sandbox ou de um admin da plataforma para forçar o webhook; depois conferir que o plano do tenant vira Recria e a fatura `paga`.
- Stripe não apareceu em nenhum fluxo do tenant (não testado).
- Há uma assinatura de teste ativa no Pagar.me (`sub_zJd4AZwCP8sQ3Qgy`) e uma fatura Pix pendente: cancelar depois pelo "Cancelar assinatura" do tenant.

## Status consolidado da varredura (2026-12-21)
Detalhe por relatório e fila sugerida: `10-STATUS-VARREDURA-2026-12-21.md`. Placar dos 154 IDs: 137 abertos, 9 parciais, 5 dependem do dono, 2 não verificáveis sem o banco, 1 refutado.
Ajustes feitos pela conferência no banco real:
- BOV-A-01: REFUTADO (pesagens só tem trg_atualiza_peso_atual; trigger_update_animal_peso não existe). Fase 0 fechada.
- ADM-04: BAIXO RISCO, sem mudança. `register_new_tenant` é executável por anon (cadastro é anterior à sessão), mas exige p_user_id existente em auth.users com o MESMO e-mail e sem empresa; precisa de UUID+e-mail de terceiro e não dá acesso a nada. Guarda auth.uid() quebraria o cadastro sem sessão.
- LIVE-13, 15, 17, 20: tratados (ver `09-ROTEIRO-P1-SONNET.md`).
Pendência combinada com o dono: validar o pagamento (webhook do gateway chamando o endereço real do Supabase) com um pagamento de sandbox contra o site publicado, SOMENTE quando o site estiver em produção. Não repetir o teste local.
