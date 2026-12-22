# Varredura dos 7 relatórios — status por ID (2026-12-21)

Método: 7 agentes de leitura (um por relatório) conferiram o código/migrations ATUAIS, sem rodar nada que grave. Banco real só consultado por mim em 2 pontos. Os agentes NÃO viram o banco: itens "não verificável" pedem consulta. Achados são de 18/12; nada foi corrigido neles desde então (as migrations de 15–21/04 e os commits de 21/12 tratam LIVE-nn, não estes IDs).

## Placar (154 itens)
| Relatório | Itens | Aberto | Parcial | Depende do dono | Não verificável | Refutado |
|---|---|---|---|---|---|---|
| 01 BOV-A (rebanho) | 17 | 13 | 3 (08, 14, 15) | 0 | 0 | 1 (A-01) |
| 02 BOV-B (repro/sanidade/nutrição) | 19 | 19 | 0 | 0 | 0 | 0 |
| 03 EST (estoque/compras) | 33 | 29 | 2 (04, 26) | 0 | 2 (21, 33) | 0 |
| 04 FIN (financeiro/vendas) | 19 | 16 | 1 (16) | 2 (01, 02) | 0 | 0 |
| 05 FRO (frota/mercado/dashboard) | 24 | 23 | 0 | 1 (21) | 0 | 0 |
| 06 ADM (admin/SaaS) | 17 | 15 | 2 (13, 17) | 0 | 0 | 0 |
| 07 LAN (landing) | 25 | 22 | 1 (17) | 2 (03, 12) | 0 | 0 |
| **Total** | **154** | **137** | **9** | **5** | **2** | **1** |

Confirmado por mim no banco real (21/12): BOV-A-01 REFUTADO (pesagens só tem trg_atualiza_peso_atual; trigger_update_animal_peso não existe). ADM-04: `register_new_tenant` não compara p_user_id com auth.uid() (falta ver quem pode executá-la).

## Fila sugerida (menor esforço, maior efeito; P = menos de 1 h)
Segurança: ADM-04 (confirmar EXECUTE da função), ADM-08 (limpar cache/React Query no logout), ADM-16 (CORS por domínio, segredo em tempo constante), ADM-01 (MFA/IP/manutenção no servidor, G).
Dinheiro: FIN-06 (erro engolido ao criar pedido), FIN-18 (saldo da conta na baixa; ler fn_conta_bancaria_protege_saldo), FRO-06 (caixa soma contas encerradas), FRO-07 (rendimento de carcaça fixo), EST-16/17/18 (limite de ajuste, reposição, estoque mínimo por filial).
Promessa/venda: LAN-01 (RFID falso), 02, 05, 06, 07, 08, 09, 14, 16, 20, 23 (todos P).
Banco: BOV-B-03 (UPDATE zera semen_produto_id), BOV-B-12 (dia da carência), BOV-A-16 (RPC de embarque).
Depende de decisão: FIN-01 (provedor NF-e), FIN-02 (Funrural/contador), FRO-21 (licença CEPEA/B3), LAN-03 (jurídico), LAN-12 (depoimentos).

Detalhe por ID (evidência arquivo:linha e o que falta) está nos relatórios 01–07; as tabelas dos agentes foram usadas como triagem, não substituem confirmar antes de corrigir.

## Corrigidos depois da varredura (21/12)
- ADM-08: logout limpa React Query, cache `supabase-api` do service worker e listas offline (`limparCachesDeLeitura`); NÃO apaga a fila de gravações pendentes. Validado ao vivo (cache de teste sumiu, bancos offline-jobs/offline-sync preservados) + 2 testes.
- FRO-06: caixa do painel só soma contas ativas e respeita a fazenda do escopo (conta sem fazenda vale em qualquer escopo). Validado no ZZ (R$ 15.327,60).
- FRO-07: painel usa o rendimento de carcaça configurado (Configurações > Bovinocultura) em projeção, custeio e valor do rebanho.
- Marca: "Elite ERP" trocado por "Tauze ERP" em manifesto PWA, User-Agent, scripts e cabeçalhos. Não renomeei o repositório do GitHub nem o projeto do Supabase (nomes externos; URL antiga continua válida).
- LAN-01: mockup deixa de prometer pesagem voluntária no bebedouro; texto agora descreve leitura de brinco com bastão e balança conectada no curral, funcionando sem sinal (o que o produto faz).
- LAN-05 (parte): link "FAQ" do menu some quando a seção FAQ está desligada nas configurações.
- LAN-07: planos não mostram mais limites inventados (5 usuários/1000 cabeças/20 GB); linha só aparece se o plano tem o valor; passou a mostrar o limite de fazendas.
- LAN-14: removido o número de exemplo 5511999999999 (o banco tem WhatsApp vazio e o código o trocava pelo de exemplo); botão do FAQ só aparece com número e usa só dígitos. Validado ao vivo: nenhum link wa.me na landing. Para ativar, cadastrar o WhatsApp em Admin > Landing.

## Estoque e financeiro: conferência no banco (21/12)
- EST-18: CONFIRMADO e corrigido em migration (20270421130000, testada com ROLLBACK, NÃO aplicada): ruptura do painel usa COALESCE(mínimo da fazenda, mínimo do produto). Teste: mínimo da fazenda alto → ruptura 0→1 com fazenda escolhida; visão consolidada inalterada.
- EST-17: PARCIALMENTE REFUTADO. A grafia 'canceled' está certa (único valor real no banco; não existe 'cancelled'). Resta só incluir pedido PARCIAL na quantidade em aberto, mas o banco não tem nenhum pedido parcial para validar e a quantidade restante depende da estrutura de itens recebidos. Não alterado.
- EST-16: NÃO alterado, decisão do dono. Estender o limite de aprovação (hoje só perda/vencimento, `tenants.settings.perda_aprovacao_acima_de`) para ajuste e doação passaria a bloquear lançamentos de clientes que já configuraram esse limite; e definir um limite padrão é regra de negócio.
- FIN-06: NÃO alterado. O `EXCEPTION WHEN OTHERS` em `registrar_nota_saida` é de propósito (o pedido do romaneio é acessório e não pode derrubar a nota). Melhorar (avisar na tela quando o pedido não nasce) exige mexer numa função financeira de 250 linhas e na tela; baixo ganho.
- FIN-18: NÃO alterado, decisão do dono. Impedir baixa maior que o saldo da conta depende de a fazenda aceitar conta negativa (cheque especial).

## Itens deixados de fora, agora tratados (21/12, a pedido: "atuar em todos")
- EST-18: migration 20270421130000 APLICADA (autorizado) e conferida na função viva.
- EST-16: migration 20270421140000 (NÃO aplicada): limite de aprovação passa a valer também para AJUSTE e DOACAO (comparação sem caixa/espaços); texto da tela de parâmetros atualizado. Impacto atual ZERO (nenhum dos 21 clientes configurou o limite). Padrão continua DESLIGADO (zero): não inventei valor. Testado com ROLLBACK: vaqueiro (sem aprovação) barrado acima do limite em ajuste/doação/perda e liberado abaixo; admin passa.
- EST-17: migration 20270421150000 (NÃO aplicada): reposição conta pedido 'partial' e, de cada pedido, só o que falta chegar (pedido − recebido em notas vinculadas, em unidade-base). Testado com ROLLBACK no pedido de teste do ZZ: 1.500 pedidos − 1.000 recebidos = +500 em aberto (a função antiga contava 0).
- FIN-06: migration 20270421160000 (NÃO aplicada) + tela de Vendas: a nota continua sendo registrada sem o pedido (design original), mas agora o motivo vai para o log e o retorno traz `pedido_romaneio_falhou`, mostrado como aviso. Compilação validada em transação desfeita; o caminho de falha em si não foi exercitado (exige romaneio concluído e perfil sem permissão).
- FIN-18: RESOLVIDO POR DESENHO, sem mudança. O modal de baixa já mostra saldo previsto em vermelho e alerta de saldo negativo/limite de crédito. Trava no servidor foi descartada: o gatilho de saldo também registra débitos que já ocorreram no banco (tarifas, conciliação), e bloqueá-los falsificaria o extrato; a trava correta seria só na baixa de contas a pagar. Hoje nenhuma das 4 contas está negativa.

## Segurança e landing (21/12, 2º lote)
- ADM-16 (parte): Sentry recebe só o id do usuário (sem e-mail), testes ajustados; `notify` passou a comparar o segredo de agendador em tempo constante (as outras 5 funções de agendador já o faziam). Edge functions só valem após deploy (NÃO feito). CORS `*`: risco aceito por ora (as funções exigem token no cabeçalho, sem cookie) e restringir sem saber o domínio de produção poderia quebrar o login; revisar quando o domínio existir.
- LAN-06 (parte): cartões dos planos não dizem mais "funcionalidades deste plano" no teste grátis (o teste é igual para todos); LAN-08: cartão do teste chama "Teste grátis", não "Plano Prenhez"; LAN-09: mockup sem marcas reais (Bunge/Nutrien) e sem "interface real", agora "Nomes e valores são de exemplo"; LAN-16 (parte): ícone da aba aponta para o favicon.svg que existe (o png não existia; apple-touch-icon removido por falta de arquivo); LAN-23: rodapé mostra o nome do sistema como cadastrado, sem forçar minúsculas.
- Ficam: LAN-02 (formulário de lead dentro do FAQ), LAN-06 (`?plan` por slug), LAN-20 (excesso de CTAs, decisão de texto), LAN-15/17/18/19/21/22 e o restante do plano.

## ADM-01 (21/12, 3º lote): MFA obrigatório e manutenção no servidor
- Migration 20270421170000 (NÃO aplicada): `fn_pode_modulo` (base de ~346 políticas de RLS) passa a recusar leitura e escrita de sessão aal1 para quem exige MFA (fator verificado ou ADMIN de organização com `mfa_required`) e a recusar não-administradores quando a organização está em manutenção. Testada em rollback com 7 casos (admin aal1 barrado em leitura e escrita, aal2 passa, manutenção barra vaqueiro e deixa admin). Impacto hoje: nenhuma das 21 organizações liga MFA obrigatório nem manutenção; só os 5 usuários com fator verificado precisam estar em aal2 (já era exigido para a tabela tenants).
- Limitações conhecidas: usuário NÃO-admin sem fator numa organização com `mfa_required` não é forçado (mesma regra de antes: só ADMIN é obrigado); bloqueio de IP e sessão única continuam só na tela (exigem claim no token ou revogação de refresh token). Aceite do relatório atendido para MFA e manutenção.

## BOV-B-12 / LIVE-04 (21/12): carência no painel
- O servidor segue igual (`liberacao` = último dia BLOQUEADO, inclusive; o romaneio recusa até o fim desse dia). Só a tela do Dashboard mudou: coluna "LIVRE A PARTIR DE" mostra o dia seguinte e "amanhã"/"em N d", nunca mais "hoje" para animal ainda bloqueado. Não validado ao vivo (exige animal em carência no ZZ).

## BOV-B-03 (21/12): edição de evento reprodutivo preserva o sêmen
- Migration 20270421180000 (NÃO aplicada): `register_reproduction_event` só altera `semen_produto_id` quando a chave vem no payload. Teste funcional em rollback no evento IATF do ZZ: com sêmen vinculado, editar só a observação mantém o vínculo (antes zerava). Hoje 0 dos 2 eventos do banco têm sêmen, então não há dado a corrigir. A tela ainda não envia o campo (a coluna só será preenchida quando a UI/estoque ligar a dose ao evento; fica como melhoria).

## LAN-02 (21/12) — P0: lead e CTA final não somem mais com o FAQ desligado
- `FAQSection` ganhou a prop `mostrarFaq`; a landing renderiza sempre o componente e o toggle `landing_show_faq` só esconde a seção de perguntas (e o JSON-LD do FAQ). Formulário de lead (`#lead-contact-form`), CTA final (`#contato`) e depoimentos ficam sempre. Teste automático das duas situações (2 testes) + conferido no navegador com o FAQ ligado (sem regressão). O estado "desligado" não foi exercitado ao vivo para não alterar a configuração real.
- Push: os commits até `47eae20b` (inclusive) já estão no GitHub (enviados pelo seu terminal).

## Landing, lote final (21/12): LAN-06 (slug), LAN-15, LAN-17, LAN-18, LAN-19, LAN-21
- LAN-06: `?plan=` leva o ID do plano (estável; planos não têm slug no banco); o cadastro resolve o nome pelo id e continua aceitando links antigos com o nome. Texto do cadastro: "Teste de 14 dias com todos os módulos. Plano de interesse: X". Não gravei o plano de interesse no tenant além do que `register_new_tenant` já guarda.
- LAN-15: o build agora gera `canonical`, `og:url`, imagem OG/Twitter absoluta, `sitemap.xml` e a linha `Sitemap:` no robots quando `VITE_SITE_URL` está definido (provado com build de teste); JSON-LD ganhou `offers` e `inLanguage`; dimensões corretas da imagem OG (1920x912). **Falta o dono definir `VITE_SITE_URL` no build de produção.** Não feito: pré-renderização (SSG), `hreflang`, título por rota.
- LAN-17: link "Pular para o conteúdo" + `<main>`, `aria-expanded/controls` no FAQ, `aria-label` no tema e nas redes sociais, foco visível e `prefers-reduced-motion`. Não feito: contraste dos textos pequenos, `htmlFor` dos formulários (LAN-13), `aria-hidden` nos emojis, foco inicial do banner de cookies.
- LAN-18: o botão "Teste Gratuito" não some mais abaixo de 480 px; barra compactada, cabe em 360 px (medido no navegador, sem rolagem horizontal). Não feito: migrar estilos inline para classes, CTA fixa no rodapé.
- LAN-19: removidos 8 arquivos sem referência (`public/1-4.png/.webp`, ~1,3 MB que iam em todo build; recuperáveis pelo histórico). Não feito: câmbio em paralelo, dimensões/srcset das imagens, preload de fontes.
- LAN-21: FAQ de 5 para 12 perguntas (preço/teste, cancelamento, segurança dos dados, importação, usuários, GTA/romaneio, diferença para planilha), todas conferidas com o que o sistema faz hoje. Não citei backup, horário de suporte, contador/LCDPR nem treinamento por falta de confirmação.

## LAN-22 (cadastro) + geocoding + FIN-02 (21/12)
- Cadastro: rótulos ligados aos campos (`htmlFor`/`id`), KPIs do painel lateral marcados "· EXEMPLO", mensagem de senha curta sem citar "6 caracteres", reenvio do e-mail de confirmação (botão após o cadastro), origem da conta (utm_*, site de referência e plano do link) gravada nos metadados do login (`raw_user_meta_data.origem`). Validado no navegador: plano por id resolve ("Plano Cria"), 6 rótulos ligados, 4 rótulos "EXEMPLO". O envio e o reenvio em si NÃO foram exercitados (criariam conta de verdade). Não feito: CNPJ/cidade no formulário, trocar `window.location.href` por `navigate`.
- Geocoding: o `User-Agent` não leva mais e-mail (navegadores ignoram esse cabeçalho em `fetch`; o serviço usa o Referer). O e-mail antigo `admin@eliteerp.com` saiu do código.
- FIN-02: pendente do contador. Pergunta pronta em `docs/pergunta-contador-barter-lcdpr.md` (seção Funrural). Hoje o LCDPR usa o líquido recebido. Quando houver resposta: implementar `lcdpr_retencao_modo` (LIQUIDO | BRUTO_E_DESPESA) em `tenant_config_fiscal`.

## BOV-B-04 (21/12): editar parto/toque revalida as regras do servidor
- Migration 20270421190000 (NÃO aplicada): na edição, as travas de PARTO (intervalo < 270 d, < 240 d da cobertura) e de TOQUE prenha (mínimo por método) voltam a valer quando muda data, tipo, resultado, dias de gestação ou status; editar só observação/técnico/custo segue livre; `forcar` continua exigindo `approve`. A busca do parto vizinho ignora o próprio evento. Testado em rollback (4 casos: só observação ok; data a 100 d recusada; com `forcar` pelo admin ok; data a 395 d ok).
- Bug antigo corrigido junto: a busca do parto vizinho só tinha limite inferior, então parto lançado/editado para mais de 270 dias ANTES de outro era recusado com a mensagem "intervalo de 395 dias (menos de 270)". Agora o intervalo é medido nos dois sentidos (vale também para lançamento novo).
- Não feito: reaplicar a inaptidão de IATF/Monta na edição; perfil sem `approve` tentando `forcar` na edição não foi testado (a regra é a mesma do lançamento novo). BOV-A-16 (RPC de embarque, P3) segue aberto.

## ADM-01, parte 2 (21/12): bloqueio de IP no servidor
- Migration 20270421200000 (NÃO aplicada): `fn_pode_modulo` recusa acesso de IP presente em `banned_ips` da organização (primeiro valor de `x-forwarded-for`; sem erro se o cabeçalho faltar). Só consulta quando a organização tem IP na lista; hoje a lista está vazia em todas (impacto zero). Testada em rollback (lista vazia, IP da lista, outro IP, sem cabeçalho). Limite: depende do cabeçalho que a infraestrutura repassa.
- Sessão única: continua só no cliente. Sem gancho de login no servidor não há como derrubar as outras sessões na hora do login; fica registrado como limitação aceita.

## FIN-02 RESOLVIDO com a regra oficial (21/12)
- Fonte: Receita Federal, "LCDPR – Perguntas e Respostas" (documento oficial, perguntas 29, 30 e 34; texto extraído do PDF baixado do gov.br). **29:** quem paga a contribuição previdenciária sobre a comercialização (Lei 8.212/91, art. 25, caput) lança a receita no Q100 pelo valor BRUTO da nota. **30:** o valor retido pelo adquirente é DESPESA no Q100, COD_CONTA "999 – Numerário em trânsito", CPF/CNPJ do adquirente em ID_PARTIC, número da nota de origem em HIST (idem para abatimentos posteriores). **34:** troca de grãos por insumos (barter): a entrega é receita e o insumo é despesa, em outro Q100, ambos na conta 999.
- Implementado: migration 20270421210000 (APLICADA): coluna `lcdpr_retencao_modo` (padrão BRUTO_E_DESPESA) e barter passa a ser lançado por padrão (a linha existente foi de NAO_LANCAR para NA_RECEBIMENTO). Importação: receita pelo bruto e despesa de retenção (natureza interna 20, conta 999, participante e nota do comprador), proporcional ao recebido; chave de sincronização agora é origem + origem_id (antes só origem_id, o que fazia a despesa sobrescrever a receita).
- Validado ao vivo no tenant ZZ: o livro tinha receita R$ 5.417,50 (líquido); após sincronizar ficou receita R$ 5.500,00 + despesa R$ 82,50 (Funrural), resultado idêntico. 97 testes do LCDPR passam (4 novos de retenção + 1 de chave).
- Atenção ao dono/contador: (1) a regra vale para quem recolhe sobre a comercialização (art. 25, caput), o caso de quem sofre retenção do comprador; (2) o código de natureza da despesa é interno do Tauze (20), o arquivo oficial só usa o tipo de lançamento; (3) retenções além do Funrural (SENAR, RAT) só entram se estiverem no valor retido do romaneio/nota; (4) financiamento rural: P&R 37 e 38 confirmam que a liberação não entra e que o bem entra como despesa quando reconhecível; mantido "só juros" nas parcelas (o documento não detalha parcela).

## Validações pedidas (21/12, noite)
- Cadastro (LAN-22) validado ao vivo com conta descartável "ZZ Cadastro Validacao" (zzcadastro1221@sharklasers.com): o link com `?plan=<id>&utm_*` criou a conta, o plano de interesse gravado foi "Plano Cria" (resolvido pelo id) e a origem (`utm_source`, `utm_medium`, `plano_link`) ficou em `raw_user_meta_data.origem`. O tenant nasceu no plano de teste de 14 dias. O reenvio do e-mail de confirmação NÃO foi exercitado: este projeto não exige confirmação por e-mail (a conta entra direto), então o botão só aparece se a confirmação for ligada. A conta de teste foi mantida (padrão ZZ).
- BOV-B-04 (migration já aplicada) validado também com perfil sem aprovação (vaqueiro, em rollback): mudar a data do parto para 100 dias do anterior é recusado; com `forcar` é recusado por falta de permissão de aprovação; editar só a observação passa.

## Rodada "o que sobra" (21/12, noite)
- BOV-A-16: RPC `rpc_embarcar_compra_animais` (migration 20270421220000, NÃO aplicada até o "Aplicar"): confere permissão de escrita em Compras, tenant e só aceita compra PENDENTE (já em trânsito ou outro status é recusado). Testada em rollback (vaqueiro recusado, tenant errado recusado, admin ok, repetir recusado). A tela passou a chamar a RPC em vez do UPDATE direto. **Atenção: aplicar a migration junto com a publicação do código**, senão o botão de embarque falha. A auditoria do embarque já existia (gatilho tr_audit_elite).
- BOV-B-14: o formulário de manejo sanitário avisa quando algum animal do alvo está há mais de 60 dias sem pesagem (ou nunca pesado), antes de lançar a dose por kg. Só aviso na tela; o servidor continua usando o peso_atual.
- LAN-13: os 5 campos que faltavam do formulário de contato da landing agora têm label ligado ao campo (nome, fazenda, e-mail, mensagem, aceite).
- BOV-B-13 (vacina x sexo/idade/prenhez) NÃO feito: exige cadastrar a faixa de aplicação de cada produto (sexo, idade mínima/máxima, proibido em prenhes) e o servidor cruzar com o alvo. Decisão de produto do dono/veterinário: quais vacinas e quais faixas valem.

## Rodada "todos os pendentes" (21/12, noite)
Feitos neste lote (código; migrations 20270421230000 e 20270421240000 testadas em rollback e AGUARDANDO "Aplicar"):
- FRO-09: o cartão "Custo por @ Produzida" não mostra mais "margem" (cotação − custo operacional); diz que é só custo operacional e não é lucro.
- FRO-11: cartões do topo do painel da frota rotulados "Disponibilidade agora" e "MTBF (histórico total)", para não confundir com os indicadores do período.
- FRO-12: sem barras de escala fixa (R$ 500 mil, 1000 h, R$ 10/L), sem setas de tendência inventadas e sem minigráficos de 5 pontos.
- FRO-13: o painel da frota lê todas as máquinas e todas as OS por páginas (antes cortava em 500/1000, podendo esconder OS aberta).
- EST-12 (migration 20270421230000): a solicitação volta de "ordered" para "approved" quando o pedido é cancelado, rejeitado, excluído ou fica aguardando aprovação; recalculada também ao reativar. Corrigido de passagem: o gatilho antigo só conhecia "cancelled" e o banco grava "canceled".
- EST-13 (migration 20270421240000 + tela Admin > Estoque > Parâmetros): tolerâncias de quantidade (padrão 5%) e preço (padrão 0%) da conferência da nota editáveis.
- FIN-07: botão "Calcular encargos" na baixa de título atrasado (multa 2% + juros 1% a.m. pro rata die, editável). Parâmetros fixos no código; ainda não há cadastro por empresa/cliente.

Continuam abertos e por que:
- Precisam de decisão do dono/produto: BOV-B-13, EST-11 (cadastro único de centro de custo), EST-14 (modelos de alçada), FIN-03/04/08/09/11/13 (regras comerciais de comissão, contrato, parcelas, faturamento parcial, crédito).
- Precisam de fornecedor externo: FIN-01 (emissão de NF-e), FIN-14 (leitura de boleto), FIN-15 (cobrança/boleto/PIX), FIN-16 (Open Finance), FRO-19/21 (ofertas, licença B3/CEPEA).
- Maiores, para planejar à parte: FIN-05 (permissões financeiras por ação), FIN-10/12, FRO-02/03/04/10/14/15/16/17.

## Decisões do dono implementadas (21/12, madrugada)
Migrations 20270421250000 (comissão) e 20270421260000 (faturamento parcial + crédito) testadas em rollback; AGUARDANDO "Aplicar" (a 260 depende da 250).
- FIN-03/FIN-13: comissão configurável por venda: base (líquido sem Funrural ou bruto) e vencimento (acompanha cada parcela recebida ou uma conta no 1º vencimento). Padrão: líquido + acompanha o recebimento. Vale para pedido de venda (nota) e para a venda de gado: o acerto do romaneio ganhou "Comissão do corretor" e gera a conta a pagar "Comissão" ligada ao romaneio, recalculada ao refazer o acerto; comissão já paga/baixada não é mexida (a regra só muda após estorno). Antes a comissão do pedido era sobre o bruto, toda no 1º vencimento. Pedidos existentes passam a valer o novo padrão para notas ainda não emitidas.
- FIN-04: no acerto, se o romaneio vem de pedido com contrato que tem rendimento mínimo e o rendimento real fica abaixo, aparece o alerta com o desconto sugerido (valor bruto × (mínimo ÷ real − 1)) e o botão "Aplicar como desconto" (ajuste nomeado "Rendimento abaixo do contrato"). Sem aplicar, o acerto só segue com motivo nas Observações (mínimo 10 letras). Não bloqueia.
- FIN-09: o pedido só vira "entregue" quando as notas não canceladas cobrem a quantidade de todos os itens; antes disso segue pendente e a nota seguinte já vem com o que falta faturar. Cancelar nota devolve a pendente se a cobertura deixar de ser total. Pedido de gado mantém a regra antiga.
- FIN-11: aviso no pedido de venda (vencidos e limite) ao escolher o cliente; o limite de crédito agora também vale para a nota de venda de gado a prazo (bloqueio só existe com limite cadastrado).
- Correção de processo: `npx tsc --noEmit` na raiz NÃO checa o código (tsconfig com referências); o certo é `npx tsc -p tsconfig.app.json --noEmit`. Com ele achei e corrigi 1 erro antigo (IdentificarAnimaisModal) e 2 meus. Os "tsc limpo" anteriores neste dia não valem; agora o projeto inteiro passa.
Ainda por fazer das decisões: FIN-08 (parcelas no acerto de gado: a tabela só aceita 1 título por romaneio e o estorno depende disso, exige redesenho), EST-11, EST-14, BOV-B-13, FIN-05 e leitura de boleto.

## Decisões do dono — segunda leva (2026-12-21)

- **EST-14 (alçada)**: tela Admin > Aprovações ganhou aviso permanente "Pedidos de compra sem controle de alçada" e dois modelos prontos (pequena: dono a partir de R$ 5.000; média: gerente de 5.000 a 20.000, dono acima). Só cliente, sem migration. Commit 38b45a3e.
- **BOV-B-13 (faixa da vacina)**: migration `20270421270000` (colunas de faixa no produto + RPC `sanidade_excecoes_faixa`, testada em rollback). Cadastro do produto tem "Faixa de aplicação"; o manejo lista os animais fora da faixa e só grava com confirmação (registra na observação). **Nenhuma faixa vem preenchida**: o veterinário cadastra/revisa produto a produto antes de valer. Commit 988904e2.
- **FIN-05 (permissões do Financeiro)**: migration `20270421280000` — `financeiro_baixa` (baixar) e `financeiro_estorno` (estornar baixa/transferência/compensação e ajustar saldo). Perfil que não marca nada segue a permissão geral (nada muda hoje); marcar só "ver" tira a ação. Testado em rollback. Commit 9addf6a9.
- **EST-11 (centro de custo único)**: migration `20270421290000` — pedido herda o centro da solicitação e a nota herda o do pedido (nunca sobrescreve escolha). Solicitação e nota usam o cadastro do Financeiro em vez de listas fixas. Testado em rollback.
- **FIN-08 (entrada + parcelas no acerto de gado)**: adiado — exige redesenho da regra "um título por romaneio" e do estorno.

- **FIN-08 (entrada + parcelas no acerto de gado)**: migration `20270421300000` (NÃO aplicada). O romaneio pode ter vários títulos; o índice único passa a cobrir só a parcela 1 (conclude_romaneio ajustada). `fn_romaneio_parcelar_titulo` é chamada pelo acerto quando vem `parcelas` (entrada, nº, 1º vencimento, intervalo); a última parcela absorve o centavo. Refazer o acerto junta as parcelas abertas e reaplica; parcela recebida bloqueia. Testado em rollback (entrada+3, refazer, entrada ≥ líquido recusada, parcela recebida bloqueia). Tela: "Receber em entrada + parcelas" no modal do acerto, com prévia.

## Frota — rodada 2026-12-21
- FRO-02/03: trato/silagem/distribuição exigem lote ou pasto; custo de referência por máquina (estimado) com recálculo mensal. Migration `20270421330000` (NÃO aplicada; testada em rollback). Não foi criada tabela de referência por classe.
- FRO-04: baixa de máquina (valor contábil, resultado, título na venda, desfazer). Migration `20270421340000` (NÃO aplicada; testada em rollback). Não foi feito o travamento de `valor_compra`/`data_aquisicao` após o primeiro uso.
- FRO-14: plano padrão pergunta se os serviços foram feitos; "não sei" nasce vencido. Modelos por classe não foram feitos.
- FRO-15 (parcial): aviso de CNH vencida e sugestão de operadores no Campo. Faltam `operador_id` e restrição de leitura do custo/hora.
- FRO-16 (parcial): leitura obrigatória no abastecimento do Campo. Faltam checklist de saída e OS de defeito pelo celular.
- FRO-17 (parcial): relatórios 29 e 30 respeitam o período. Faltam relatórios novos e a propagação de erro ao visualizador.

## Pendências do lado do sistema — segunda rodada 2026-12-21
Conferido no navegador (tenant ZZ): cadastro de máquina, baixa e desfazer, trato sem/com lote, aviso de defeito no Campo, conciliação da DRE, contraste da landing.
- Frota: baixa nos cartões; indicadores ignoram máquina baixada; FRO-15 (custo do operador só para Financeiro, migration `20270421350000` NÃO aplicada); FRO-16 (aviso de defeito; checklist de saída é a aba existente); FRO-17 (falha de relatório aparece como erro). Faltam: `operador_id` no apontamento, relatórios novos, overflow horizontal da tela de máquinas em 1280 px.
- FIN-12: (a) feito; (c) já estava; (b) custo de formação do bezerro depende de regra do dono.
- Estoque: EST-22, 24 (sem o botão "gerar solicitação"), 26 (alerta após 3 dias; sem trava remetente=recebedor), 28, 30 (sem a embalagem órfã), 31, 32 (tela removida). Migration `20270421360000` NÃO aplicada. Não feitos: EST-21, 23, 25, 27, 29, 33.
- Bovinocultura: BOV-A-10 (migration `20270421370000` NÃO aplicada), A-11 parcial (busca por chip/brinco exato), A-14. Não feitos: A-07, 08, 09 (indicador de lotação), 12, 13.
- Landing: contraste dos textos fracos. `hreflang` não se aplica (não há versão em outro idioma neste app; o item do documento 12 estava errado). Não feitos: pré-renderização; cor do botão verde (branco sobre #00b865 = 2,6:1) é escolha de marca.
- Cadastro (LAN-22): sem sobras além do reenvio de e-mail, não exercitável sem confirmação por e-mail ligada.

## Rodada "todas as demais correções" (2026-12-21)

Feito e commitado (sem push):
- Custo de formação do bezerro nascido, por fazenda (só margem; não altera DRE nem LCDPR). Vazio = como antes.
- BOV-A-07/08/09: avisos no GMD (pesagem de entrada, pares descartados), abate por sexo e raça, confinados fora da lotação.
- BOV-A-12/13: kg condenados e motivo por animal no acerto; validade da GTA (vencida recusa o embarque).
- Frota: relatórios de rateio, fretes, vencimentos, máquinas paradas e consumo por operador; vínculo com o cadastro de operadores; abas quebram linha em 1280.
- EST-21 (rastreabilidade inclui saídas do estoque), EST-23 (saldo inicial com lote e por depósito), EST-27 (segunda contagem acima de X%, desligada por padrão), EST-29 (nota de despesa apropriada a um lote), EST-25 (só índice).
- EST-33: permissões das telas de compras. Landing pré-renderizada no build.

Migrations ainda NÃO aplicadas: 20270421350000 a 20270421440000 (dez arquivos).
Aplicar ANTES de publicar o front (custo do operador, validade da GTA e limite de contagem dependem delas).

Fica de fora: gravar no manejo o lote que a baixa consumiu (resto do EST-21); inventário rotativo agendado (resto do EST-27);
apropriação a máquina/pasto na nota (resto do EST-29); razão incremental (EST-25, sem necessidade no volume atual: até 30
lançamentos por produto e depósito).

Não conferido ao vivo: campo do custo do bezerro, custo do operador, limite de segunda contagem, apropriação da nota,
condenação e validade da GTA (as quatro últimas dependem das migrations ou de lançar dados).

## Fechamento das sobras (2026-12-21) — substitui as três listas "não aplicadas / fica de fora / não conferido" acima

- Feito: manejo grava o lote consumido (EST-21); razão de estoque incremental (EST-25); inventário rotativo agendado (EST-27);
  apropriação de nota a máquina, pasto ou lote (EST-29).
- Migrations 20270421350000 a 20270421500000 **APLICADAS** no banco em 21/12 (ensaiadas antes em transação desfeita).
- Revisão independente do código achou 5 problemas, corrigidos (20270421490000 e tela): segunda contagem podia ser pulada;
  destino do custo passava para a nota seguinte; apropriação falhava em nota com retenção; rastreabilidade listava consumo
  estornado; detalhe do custo do animal não somava o custo de formação (fechamento do confinamento também passou a somar).
- Conferido ao vivo (tenant ZZ): custo do bezerro, custo do operador, limite de segunda contagem, contagem rotativa, saldo
  inicial com lote, apropriação a máquina e a lote, campos de condenação no acerto e validade da GTA no embarque.
- Testes: 2432 passando, tipos sem erro, build ok.

Limites que ficam: apropriação a pasto com animais foi testada só na regra de divisão (no tenant de teste o pasto estava
vazio); título de imposto retido não entra na apropriação (mesma regra do rateio do Financeiro). Seguem para "um segundo
momento", por decisão do dono: emissão de NF-e, cobrança e Open Finance.

Rastreabilidade (20270421500000): manejo em grupo passou a listar cada animal, e manejo antigo sem lote gravado aparece pelo lote que a baixa consumiu.

## Itens que não tinham sido conferidos (2026-12-22)

- CI: parava no lint por um erro da correção de 21/12; corrigido, junto com dois arquivos fora de formato e o e-mail de
  privacidade que o build exige.
- Site: **não está publicado**. O repositório não publica sozinho e os domínios app/www.tauze.com.br não têm endereço no DNS.
- Apropriação a pasto: conferida no banco em transação desfeita (3 e 1 cabeças = 75% e 25%) e coberta por teste.
- Avisos de ganho de peso: conferidos no banco (entrada = 1, descartado = 1) e o texto coberto por teste.
- Retenção de serviço: passou a ser rateável (20270421510000, aplicada). Nota de R$ 1.000 com ISS de R$ 50 leva
  R$ 1.000 ao custo, não R$ 950. Funrural segue fora. Não havia título de retenção lançado, então nenhum custo antigo muda.

## Pendências de 22/12 — travas de servidor (APLICADAS com autorização do dono)

- 20270421520000: solicitação de compra aprovada ou recusada volta para aprovação se for editada (EST-01); quem abriu não
  aprova, exceto administrador (EST-02); lote com animais não é excluído nem encerrado pela API (BOV-A-04); parcelas da
  nota de saída têm de fechar com o líquido (FIN-06); quem administra usuários sem ser administrador só concede o que tem
  (ADM-05). Falta no ADM-05 a mesma conferência na função de convite (`admin-invite-user`).
- 20270421530000: formulário de contato com consentimento registrado e limite de envios (LAN-13).

## Rodada de pendências 22/12 — migrations 20270421520000 a 20270421550500 APLICADAS (autorizado pelo dono)

- Feitos: BOV-A-02/03/06/17, BOV-B-02/05/06/07/08/09/10/11/15/16/19; EST-05/08/09/10/19/24, FIN-17/19,
  FRO-05/08/18/20/22/23; LAN-04/05/10/13/17/18/19/24/25; ADM-02/09/11.
- Parciais: EST-04 (falta justificar compra sem cotação), EST-20 (sem quarentena de lote), FRO-19 (sem botão de fechar
  negócio), FRO-24, BOV-B-02 (hormônio/sêmen em lote depende do B-01).
- Grandes, não iniciados: BOV-B-01, EST-06, EST-07, FIN-14, ADM-12.
- Dependem do dono: publicar as funções `market-push-alerta` (FRO-20) e `admin-invite-user` (ADM-05); CAPTCHA ou hook de
  login no Supabase (ADM-02); ECC mínimo e vínculo do calendário sanitário (BOV-B-19); limite para compra sem cotação;
  subir `TERMS_VERSION` após o texto de privacidade novo.
- Testes: 2.480 passando, lint, tipos, formato e build ok; testes de tela públicos 9/9.

Revisão independente da rodada: cancelamento de pedido falhando para quem não aprova, brinco de outra organização na
mensagem do lote de reprodução e limite do formulário de contato corrigidos na migration 20270421560000 (ensaiada,
aguarda autorização). Convite de usuário agora confere as permissões do perfil (vale após publicar a função); trato
lançado sem sinal não fica mais preso por desvio.

## Itens grandes, parciais e restantes (22/12) — código no GitHub (52a849b7); migrations 202704216[0-9]* (exceto 560000) NÃO aplicadas

- Feitos ou avançados: BOV-B-01/02/17/18/19, BOV-A-11, EST-03/04/06/07/15/20/26, FIN-14, ADM-06/07/12/14/15, FRO-01/19/24,
  LAN-11/20.
- Sobras: ADM-14 (desconto/preço abaixo da tabela, reabertura de período, fila de pedir e aprovar); ADM-06 (plano_id,
  recontagem na reativação, restrição de módulo com plano desconhecido); ADM-07 (algumas RPCs e arquivos ainda legíveis);
  EST-03 (reabrir cotação); EST-06/07 (fotos, estorno de frete e retenções); EST-20; BOV-B-17 (exigências vêm vazias);
  BOV-B-03; recorrência só em contas a pagar.
- Publicar após aplicar: funções `admin-invite-user` e `api-v1`.
- Testes: 2.497 passando, lint, tipos, formato e build ok; telas com login não conferidas.

**APLICADO em 22/12** com autorização do dono: as 17 migrations 202704216*, e publicadas `admin-invite-user` (v22) e `api-v1` (v4). Conferido: uso diário (em transação desfeita), funções recusando sem login, CI verde.

## Teste de gravação pela tela (22/12, tenant ZZ)

Passaram: recorrência (3 títulos) e prorrogação com juros; importação de parceiros com prévia, erro por linha e desfazer; recebimento de compra, nota, abatimento da falta e devolução; lançamento em lote com baixa de sêmen (e recusa de matriz recém-parida, sem baixa); limites de nutrição e de operação (salvos e restaurados).

Corrigido (b90fd24e):
- A nota não usava o recebimento conferido a menos que a pessoa o escolhesse: entrava no estoque a quantidade da nota e o recebimento ficava "aguardando nota". Agora vem selecionado.
- A devolução mostrava como disponível a quantidade da nota, e não o que chegou (o banco já barrava).
- O pedido recém-criado não aparecia na lista do recebimento até recarregar.

Segunda rodada: importação de produtos, pastos, contas a pagar e a receber (criar, recusar linha errada, desfazer); protocolo IATF de novilhas completo (4 etapas, baixa de hormônio e sêmen, regra dos 28 dias com lançamento forçado, conclusão); Modo Campo: Vacinar/Tratar, Apartar e nota de cocho.
Corrigido: a lista de protocolos mostrava "0 matrizes" logo após criar, até recarregar.
Terceira rodada: envio sem sinal (tratamento, sobra e nota de cocho guardados e enviados uma única vez; também com "rede ruim", aparelho achando que tem sinal) e trato lançado a partir do Cocho.
Corrigido: "Lançar trato" no Cocho do Modo Campo só trocava de tela (agora abre o formulário); aviso "0 operação(ões)" sem sinal.
Sem sinal foi simulado no navegador do computador, não em celular no campo; Apartar, Pesar, Mover, Nasceu e Morreu não foram testados sem sinal.

### Quarta rodada (22/12): sem sinal em Apartar, Pesar, Mover, Nasceu e Morreu

- Apartar, Pesar, Mover de pasto e Nasceu: guardados sem sinal e enviados uma vez cada (conferido no banco).
- Corrigido: Mover de pasto não listava pastos sem sinal; Nasceu não carregava fazenda e raça (obrigatórias) e abria sem data de nascimento; listas demoravam ~15 s; aviso de pendências cobria o botão Salvar.
- **Resolvido (crítico):** baixa, estorno, descarte e indenização falhavam para qualquer cliente (RLS de `audit_logs`). Migração `20270422100000_auditoria_das_baixas_por_funcao.sql` **aplicada em 22/12**; as cinco operações testadas com ROLLBACK e a baixa presa do ZZ-MORRE reenviada pela tela com sucesso.
- Também: ícones do Modo Campo trocados e nome do menu alinhado à esquerda.
- Sem sinal foi simulado no navegador do computador, não em celular no campo.

### Quinta rodada (22/12): sobras do modo sem sinal e varredura de permissões

- App sem internet: não abria (service worker sem rota de navegação; login, conta e fazenda dependiam do servidor). Corrigido e conferido em Chromium com sessão e conta fictícias no aparelho (abre em ~3 s). Falta celular real com o site publicado.
- Baixa por abate, roubo e doação conferidas pela tela; nascimento com data, lote e pasto conferido no banco; nomes de lote no Mover sem sinal; aviso "Sem sinal" na lista de animais (não reproduzido na tela); ícone da janela de baixa.
- Varredura de funções com permissão do usuário: um caso (`tenants_reativa_apos_pagamento`). Migração `20270422200000_reativacao_grava_auditoria.sql` testada com ROLLBACK e **não aplicada**.
- Para publicar: definir `VITE_PRIVACY_EMAIL` (o build de produção recusa sem ele).

### Sexta rodada (22/12)

- Migração `20270422200000` (gatilho de reativação) **aplicada** e conferida com ROLLBACK.
- A conta guardada no aparelho é relida quando o sinal volta (teste automático).
- Sete ações do Modo Campo conferidas em tela de 375 px (simulada); aviso "Sem sinal" da lista de animais reproduzido.
- Teste em celular real: roteiro em `11-ROTEIRO-CELULAR-E-PUBLICACAO.md`; depende de publicar.
