# 10 — Página inicial, Painel Executivo, Relatórios e Usabilidade Transversal

Levantamento feito em 23/12/2026 **somente a partir do código atual** (sem consultar análises, testes ou histórico anteriores). Nada foi executado: nem servidor, nem navegador, nem banco. Cada achado traz a evidência lida (arquivo:linha) e a marca **[confirmado no código]** ou **[hipótese a testar ao vivo]**.

Ótica da leitura: dono, gerente, capataz e escritório de fazenda de gado de corte, usando celular com sinal ruim no curral e computador no escritório.

Severidade: **P0** impede vender ou usar, promessa falsa grave, perda de dado · **P1** compromete conversão ou uso diário · **P2** melhoria relevante · **P3** acabamento.

Contagem: **69 achados** — P0: 2 · P1: 22 · P2: 36 · P3: 9.

---

## (a) Mapa do que existe

### a.1 Página inicial (rota `/` sem login — `src/pages/LandingPage.tsx`)

A página é montada em duas "gerações" de código que convivem: a nova (`HeroSection`, `Secoes`, `PricingSection`, `PainelDemo`, classes `v2-*` em `LandingVisual.css`) e a antiga (`InteractiveAppMockup`, `FAQSection`, `LeadFormSection`, `FooterSection`, com estilo inline e remendada por seletores `[style*=...]`).

| #   | Seção (componente)                                                   | Conteúdo                                                                                                                                            | Botões / links → destino                                                                                                                                               |
| --- | -------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| 0   | Letreiro (`TickerSection`)                                           | Só dólar e euro (AwesomeAPI). Some se a API falhar ou se o admin desligar                                                                           | Botão pausar/retomar                                                                                                                                                   |
| 1   | Barra fixa (`HeroSection`)                                           | Marca, links, tema                                                                                                                                  | `#modulos`, `#demo` (se houver), `#fluxo`, `#planos`, `#faq` (se ligado), **Entrar → /login**, **Teste grátis de 14 dias → /cadastro**, alternar tema, menu hambúrguer |
| 2   | Herói                                                                | Sobretítulo fixo "ERP rural nativo do campo", título e subtítulo vindos de `system_settings` (padrão genérico), painel de exemplo e celular animado | **CTA → /cadastro**; "Ver o sistema por dentro" → `#demo` ou `#modulos`                                                                                                |
| 3   | Faixa de fatos (`FaixaNumeros`)                                      | "9 módulos", "Sem redigitação", "14 dias de teste", "Sem sinal"                                                                                     | —                                                                                                                                                                      |
| 4   | Módulos (`Modulos`)                                                  | 9 cartões (padrão no código ou `landing_features` do admin)                                                                                         | —                                                                                                                                                                      |
| 5   | Demonstrativo (`InteractiveAppMockup`, id `demo`)                    | 4 abas simuladas: Bovinocultura (pesagem com bastão), Frota, Finanças (OFX), Compras                                                                | "Simular leitura do brinco", "Ver Cotações/Aprovar/Reiniciar", **"Ver módulo completo no ERP →" → /cadastro**                                                          |
| 6   | Planilha × Tauze (`AntesDepois`)                                     | Tabela de 4 linhas                                                                                                                                  | —                                                                                                                                                                      |
| 7   | Como funciona (`Fluxo`, id `fluxo`)                                  | 4 passos Campo → ERP → Financeiro → Indicadores                                                                                                     | —                                                                                                                                                                      |
| 8   | Por que o Tauze (`PorQue`)                                           | 3 razões + 4 vantagens (importação, dados são seus, PWA, suporte humano)                                                                            | —                                                                                                                                                                      |
| 9   | Planos (`PricingSection`, id `planos`)                               | Bloco do teste grátis + planos públicos de `saas_plans` + campanha de `fn_saas_campanha_publica`                                                    | **Teste grátis → /cadastro**; por plano → `/cadastro?plan=<id>`; sem planos: "FALAR COM ESPECIALISTA" → `#lead-contact-form`                                           |
| 10  | Depoimentos (dentro de `FAQSection`)                                 | Só aparece se o admin cadastrar (`landing_testimonials`); vazio por padrão                                                                          | —                                                                                                                                                                      |
| 11  | Perguntas frequentes (id `faq`)                                      | 12 perguntas padrão ou `landing_faq_items`; JSON-LD FAQPage                                                                                         | Sanfona                                                                                                                                                                |
| 12  | Fale com um especialista (`LeadFormSection`, id `lead-contact-form`) | Nome*, e-mail*, celular, fazenda, mensagem, cabeças, aceite LGPD, armadilha anti-robô                                                               | "FALAR COM ESPECIALISTA" → `insert` em `saas_leads` (visível só no painel SaaS)                                                                                        |
| 13  | Chamada final (id `contato`)                                         | "Pronto para transformar a gestão da sua fazenda?"                                                                                                  | **Teste grátis → /cadastro**; "Falar no WhatsApp" → `wa.me` (só se número cadastrado)                                                                                  |
| 14  | Rodapé (`FooterSection`)                                             | Marca, 7 nomes de módulo, redes sociais (se cadastradas), Termos, Privacidade, Preferências de cookies (se houver rastreador), e-mail, copyright    | 7 links → todos `#modulos`; `/termos`; `/privacidade`; `mailto:`                                                                                                       |
| 15  | Flutuantes                                                           | Botão WhatsApp (se número cadastrado) e aviso de cookies (se GA/Pixel/PostHog configurado)                                                          | `wa.me`; "Só essenciais" / "Aceitar"                                                                                                                                   |

Infra: `index.html` (título, description, Open Graph, JSON-LD SoftwareApplication), `scripts/prerender-landing.mjs` + `src/prerender/landingEntry.tsx` (HTML estático da landing dentro de `dist/index.html`), plugin `seo-url-publica` em `vite.config.ts` (canonical, og:url, sitemap e linha Sitemap do robots **só se** `VITE_SITE_URL` existir), `public/robots.txt`, `public/manifest.webmanifest` (duplicado do manifesto gerado pelo VitePWA), `src/lib/consent.ts`, `src/lib/landingTrack.ts` (eventos de funil só com aceite), `src/pages/Legal/*` (Termos e Privacidade).

### a.2 Painel Executivo (rota `/painel` — `src/pages/Dashboard`)

| Bloco                                         | O que mostra                                                                                                                                                                                        | Fonte do número                                                                                                                     |
| --------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------- |
| Faixa de limite de animais                    | Aviso de plano                                                                                                                                                                                      | `LimiteAnimaisBanner`                                                                                                               |
| Cabeçalho                                     | Título, fazenda ativa, "Atualizado às hh:mm", MODO TV, ATUALIZAR                                                                                                                                    | `useExecutiveData` (16 consultas React Query, refetch 5 min)                                                                        |
| Primeiros passos                              | 8 passos de implantação para o administrador                                                                                                                                                        | `PrimeirosPassos` (contagens em `pastos`, `lotes`, `animais`, `contas_bancarias`, `depositos`, `profiles`, `movimentacoes_estoque`) |
| Ações rápidas                                 | Pesagem, Manejo sanitário, Movimentar lote, Novo animal, Abastecimento, Conta a pagar                                                                                                               | Navegação simples para a tela do módulo                                                                                             |
| Indicadores (padrão: 4)                       | Rebanho, GMD, Lotação, Saldo em Caixa. Disponíveis no catálogo: Prenhez, ECC, Mortalidade, Resultado do Mês, Valor de Estoque, Diesel, Custo por @ Produzida, Valor do Rebanho a Mercado, Boi Gordo | Ver tabela abaixo                                                                                                                   |
| Hoje na fazenda                               | Manejos atrasados/hoje/7 dias, animais em carência, itens abaixo do mínimo, contas a pagar vencidas/7 dias, a receber vencidas                                                                      | `sanidade`, RPC `get_dashboard_resumo`, `produtos`, `contas_pagar`, `contas_receber`                                                |
| Gráfico "Performance do Rebanho (12 semanas)" | GMD / PESO / @ por semana                                                                                                                                                                           | `pesagens` dos últimos 150 dias, cálculo no navegador (`homeCalc.serieSemanal`)                                                     |
| "Análise estratégica"                         | Próximo lote a fechar, desvio da meta de GMD, carência de abate                                                                                                                                     | `homeCalc.projecaoPorLote`, meta do lote ou do admin, RPC resumo                                                                    |
| Atividades recentes                           | Até 12 itens de pesagem, sanidade e reprodução                                                                                                                                                      | 8 últimas linhas de cada tabela                                                                                                     |

| Indicador                  | Fórmula / fonte (arquivo)                                                                                                        |
| -------------------------- | -------------------------------------------------------------------------------------------------------------------------------- |
| Rebanho                    | RPC `get_dashboard_resumo` (ativos + quarentena); fallback contagem em `animais` (`livestockOverview.ts:47-81`)                  |
| GMD                        | RPC `get_dashboard_gmd` 30 dias, média ponderada por nº de animais entre fazendas (`useExecutiveData.ts:206-226`)                |
| Lotação                    | RPC `get_paddock_lotation_summary`: UA/ha e % da capacidade (`kpiCatalog.ts:171-204`)                                            |
| Prenhez                    | `analisarCiclo` sobre `eventos_reprodutivos`: prenhas ÷ diagnosticadas (`livestockOverview.ts:198-235`)                          |
| ECC                        | Último escore por animal; % abaixo de 3 (`useExecutiveData.ts:718-746`)                                                          |
| Mortalidade                | Mortes 12 meses ÷ rebanho médio (início + fim)/2 (`useExecutiveData.ts:468-504`, `homeCalc.ts:228-236`)                          |
| Saldo em Caixa             | Soma de `contas_bancarias.saldo_atual` ativas; minigráfico retroativo por `movimentos_bancarios` (`useExecutiveData.ts:315-408`) |
| Resultado do Mês           | RPC `financeiro_dre` do dia 1 até hoje + `montarDre`                                                                             |
| Valor de Estoque           | `produtos.estoque_atual × custo_medio`                                                                                           |
| Diesel (30 dias)           | Soma de `abastecimentos.litros` e `valor_total`                                                                                  |
| Custo por @ Produzida      | RPC `get_dashboard_custeio` (só com um escopo)                                                                                   |
| Valor do Rebanho a Mercado | `valorDoRebanho` sobre todos os animais ativos × preço da praça (`fn_preco_boi_praca`) ou CEPEA                                  |
| Boi Gordo                  | `vw_mercado_cotacoes` indicador `boi_gordo_cepea`                                                                                |

Preferência de indicadores: navegador (`metricsStorage`) → perfil → empresa → padrão. A escolha é feita em **Administração › Configurações › "Seletor de Métricas"** (`SystemSettingsTab.tsx:942`), não no painel.

### a.3 Relatórios (rota `/relatorios` — `src/pages/Reports`)

Catálogo de 39 relatórios (`catalogo.ts`):

- **Pecuária (8):** Ganho de Peso (GMD), Pastos e Lotação, Inventário do Rebanho, Manejos Sanitários, Confinamento, Evolução do Rebanho e Desfrute, Desmama, Carência Vigente.
- **Financeiro (11):** Fluxo de Caixa, DRE Gerencial, Contas a Pagar, Contas a Receber, Extrato por Conta, Razão por Categoria e Centro de Custo, Inadimplência por Idade, Fluxo Previsto × Realizado, Resultado por Lote Vendido, Posição de Financiamentos, Contas Bancárias.
- **Frota (10):** Custo da Frota, Consumo de Diesel, Plano de Manutenção Preventiva, Ordens de Serviço, Abastecimentos, Rateio do Uso, Fretes, Vencimentos, Máquinas Paradas, Consumo por Operador.
- **Suprimentos (2):** Posição de Estoque, Pedidos de Compra.
- **Comercial (4):** Pedidos de Venda, Vendas de Gado por Comprador, Posição de Contratos, Funrural Retido.
- **Governança (1):** Log de Auditoria.

Handlers que existem mas **não estão no catálogo**: `reproducao`, `dietas`, `lotes`, `pesagens`, `clientes`, `perfis-usuario` (`report-handlers/index.ts:15-46`).

Fluxo: lista (grade ou lista) → clique abre `ReportViewer` (modal) com cartões de resumo + `ModernTable` paginada no servidor (15 por página). Período global escolhido pelo ícone de calendário (`PeriodSelectorModal`: mês atual, mês passado, 90 dias, ano, personalizado); 20 relatórios respeitam o período, os demais são "posição de hoje". Saídas: CSV (`exportToBrazilianCSV`), PDF rasterizado (`html2pdf.js`), impressão do navegador, compartilhar. Limite de exportação: 10.000 linhas. Tempo limite por consulta: 10 s (`useReportData.ts:43-47`).

### a.4 Padrões transversais

| Padrão                  | Como é hoje                                                                                                                                                                                                         | Onde                              |
| ----------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------- |
| Formulário/modal padrão | `SidePanel` (painel lateral; tela cheia no celular). 145 usos em 131 arquivos. `role="dialog"`, foco preso, devolve o foco. Fecha com Esc e clique fora **sem perguntar**                                           | `components/Layout/SidePanel.tsx` |
| Confirmação             | `ConfirmContext` (`confirm`, `askText`) e `lib/dialogos.ts`. Foco no "Cancelar", Esc cancela, variante vermelha para excluir/forçar. Apenas 1 `window.confirm` e 1 `window.prompt` restantes (fallback)             | `contexts/ConfirmContext.tsx`     |
| Botões                  | `.primary-btn` e `.glass-btn` com `text-transform: uppercase`; rodapé do painel: Cancelar à esquerda, primário à direita                                                                                            | `index.css:385-448`               |
| Rascunho                | `useFormDraft` (sessionStorage, 32 formulários) e `usePersistentState` (sessionStorage + tabela `user_drafts`, 45 arquivos)                                                                                         | `hooks/`                          |
| Seleção com busca       | `SearchableSelect` / `AsyncSearchableSelect` (sem teclado, sem ARIA)                                                                                                                                                | `components/Forms/`               |
| Tabela                  | `ModernTable` (75 usos; 17 com cartões no celular; 1 com ordenação); `useServerPagination` em 12 telas; `VirtualGrid` em 2                                                                                          | `components/DataTable/`           |
| Feedback                | `react-hot-toast` no canto inferior esquerdo; tradutor global de erro técnico (`lib/erroGlobal.ts`); `EmptyState`, `LoadingSkeleton`, `Skeleton`                                                                    | —                                 |
| Navegação               | `Sidebar` (11 grupos, gaveta no celular), busca global `CommandPalette` (Ctrl+K), atalhos Alt+1…9, Alt+N, Alt+P, Alt+T, Alt+F                                                                                       | `App.tsx:217-234`                 |
| Ajuda                   | `AjudaPanel`: artigo em `public/ajuda/<módulo>.md` (5 artigos), WhatsApp, e-mail, reabrir primeiros passos                                                                                                          | `components/Ajuda/`               |
| Copilot                 | `GlobalCopilot`: resposta fixa simulada; só aparece com `VITE_COPILOT_ENABLED=true`                                                                                                                                 | `Layout.tsx:223-224`              |
| Offline                 | Fila do curral `offlineJobs` (14 tipos de lançamento, IndexedDB, nunca descarta sozinha), cache de listas `offlineCache`, "Preparar para o campo", fila própria da Frota, fila genérica antiga `OfflineSyncContext` | `lib/`, `contexts/`               |
| PWA                     | Service worker próprio (`sw.ts`): precache de todo o build, NetworkFirst para a API, atualização por toast "Nova versão disponível"                                                                                 | `vite.config.ts:80-157`           |

---

## (b) Achados

### PÁGINA INICIAL

#### LAND-01 — Google Analytics, Meta Pixel e script de chat são injetados sem consentimento, inclusive dentro do sistema logado

- **Severidade:** P0 · **Tipo:** bug (LGPD) · **[confirmado no código]** (efeito só aparece quando o dono do SaaS preencher os IDs no painel)
- **Evidência:** `src/contexts/SystemSettingsContext.tsx:323-408` injeta `ga-gtag-src`, `fb-pixel-script`, `fb-pixel-noscript` e `landing-chat-container` sempre que há ID, sem ler `lerConsentimento()`. O provedor envolve o app inteiro (`src/App.tsx:488`). A landing tem uma segunda injeção, esta sim condicionada ao aceite (`src/pages/LandingPage.tsx:100-141`, ids `ga-script`/`fb-pixel`). Ao recusar, só se procura `#ga-script, #fb-pixel` (`LandingPage.tsx:54`).
- **Hoje:** o visitante clica "Só essenciais" e o GA/Pixel carregam do mesmo jeito pela outra via; o usuário logado também é medido em todas as telas do ERP. O aviso diz "Você pode recusar sem perder nenhuma função" (`CookieConsent.tsx:50`) e a Política afirma "Sem o aceite, nada disso é carregado" (`PoliticaPrivacidade.tsx:171-173`).
- **Deveria:** nenhum rastreador de terceiros sem aceite; dentro do ERP, GA/Pixel de marketing não devem carregar.
- **Correção:** apagar os blocos 6, 7 e 8 do efeito em `SystemSettingsContext.tsx` (e os blocos 5, que duplicam a landing). Deixar GA/Pixel só em `LandingPage.tsx`. O script de chat deve ir para a landing, atrás do mesmo aceite (ou de categoria própria no aviso). Incluir Google, Meta e o fornecedor do chat em `SUBPROCESSADORES` (`src/lib/legal.ts:16-37`).
- **Verificar:** com IDs de teste no admin, abrir `/` em aba anônima, clicar "Só essenciais" e conferir na aba Rede que não há chamadas a `googletagmanager.com` nem `connect.facebook.net`; repetir logado em `/painel`.

#### LAND-02 — Termos e Privacidade publicados como "minuta", sem foro e sem identificação da empresa

- **Severidade:** P0 · **Tipo:** conteúdo · **[confirmado no código]**
- **Evidência:** faixa amarela fixa "Minuta em revisão jurídica… ainda precisa ser validado por advogado antes de valer como contrato" (`src/pages/Legal/LegalLayout.tsx:38-52`); "Fica eleito o foro a ser definido em contrato" (`TermosDeUso.tsx:60`); nenhum CNPJ, razão social ou endereço em Termos, Privacidade ou rodapé (`FooterSection.tsx:60-216`). O cadastro exige aceitar esses mesmos termos (`TenantRegistration.tsx:104`).
- **Hoje:** quem cria a conta aceita um contrato que se declara sem valor; o pecuarista (e o contador dele) não sabe quem é a empresa por trás.
- **Deveria:** texto final revisado, com razão social, CNPJ, endereço, foro e encarregado, e rodapé com os mesmos dados.
- **Correção:** fechar o texto com advogado; remover a faixa; preencher o foro; criar constantes em `src/lib/legal.ts` (`RAZAO_SOCIAL`, `CNPJ`, `ENDERECO`) exigidas no build de produção, como já é feito com `VITE_PRIVACY_EMAIL` (`vite.config.ts:65-79`); exibi-las em `LegalLayout` e `FooterSection`. Atualizar `TERMS_VERSION`.
- **Verificar:** abrir `/termos` e `/privacidade` sem a faixa e com os dados; rodapé mostra CNPJ.

#### LAND-03 — O título padrão não diz o que o produto é nem para quem

- **Severidade:** P1 · **Tipo:** conteúdo / SEO · **[confirmado no código]** (o texto em produção depende do que está em `system_settings`)
- **Evidência:** padrão "Tecnologia de Precisão que Transforma sua Produção" e subtítulo "O ERP rural completo para gestão de rebanho, frota, financeiro e estoque em uma única plataforma integrada" (`SystemSettingsContext.tsx:63-66, 199-204`); sobretítulo fixo "ERP rural nativo do campo" (`HeroSection.tsx:124`). O HTML pré-renderizado sempre sai com esse padrão (`landingEntry.tsx:11-22`).
- **Hoje:** em 5 segundos o pecuarista lê uma frase que serve para qualquer software; "ERP", "plataforma integrada" e "tecnologia de precisão" são jargão de TI. É também o H1 que o buscador indexa.
- **Deveria:** dizer gado de corte, arroba e o ganho concreto.
- **Correção:** trocar os padrões (nos dois pontos do arquivo) por texto de campo, por exemplo — título: "Saiba quanto custa cada arroba que a sua fazenda produz"; subtítulo: "Pesagem, sanidade, lotes, pastos, estoque, máquinas e financeiro no mesmo lugar. O que o capataz lança no curral, com ou sem sinal, chega pronto ao escritório."; sobretítulo: "Gestão de fazenda de gado de corte". Conferir o valor gravado em `system_settings`.
- **Verificar:** ver o código-fonte de `dist/index.html` após o build e a landing ao vivo.

#### LAND-04 — A landing pré-renderizada é apagada e trocada por uma tela "SINCRONIZANDO SESSÃO SEGURA..."

- **Severidade:** P1 · **Tipo:** SEO/desempenho · código **[confirmado]**; duração do efeito **[hipótese a testar ao vivo]**
- **Evidência:** `main.tsx:31` usa `createRoot(...).render` (não hidrata); enquanto `useAuth().loading` é verdadeiro, `AppContent` devolve um spinner índigo de tela cheia com o texto em maiúsculas "Sincronizando Sessão Segura..." (`App.tsx:153-190`); depois vem o `LoadingSkeleton` "Carregando página inicial..." do `React.lazy` (`App.tsx:100-113`). O pré-render usa valores padrão: sem demonstrativo (`landing_mockup_type: 'image'`, `SystemSettingsContext.tsx:83`, contra `'imagem'` esperado em `LandingPage.tsx:153`) e planos como "Carregando ofertas comerciais..." (`PricingSection.tsx:62`).
- **Hoje:** o visitante vê a página, ela some, aparece um spinner com cor e texto estranhos à marca, um esqueleto, e a página volta, possivelmente com outro título e com a seção de demonstração surgindo no meio.
- **Deveria:** a primeira pintura ser a definitiva.
- **Correção:** (1) em `/` sem token `sb-*-auth-token`, não mostrar o spinner: renderizar a landing direto (importação estática ou `hydrateRoot`); (2) alinhar o padrão `landing_mockup_type` para `'simulador'`; (3) gerar o pré-render com os textos reais (ler `system_settings` e `saas_plans` no build); (4) trocar a tela global de carregamento por algo neutro: fundo da marca e "Carregando…".
- **Verificar:** Lighthouse móvel (CLS e LCP) em `/`; gravar o carregamento com rede "3G lenta".

#### LAND-05 — Promete bastão e balança no celular "Android e iPhone", mas a conexão não funciona no iPhone

- **Severidade:** P1 · **Tipo:** conteúdo (promessa parcial) · **[confirmado no código]**
- **Evidência:** "Leia o brinco eletrônico com o bastão, pese e passe para o próximo animal, mesmo sem internet" e "Leitura de brinco eletrônico com bastão e balança conectada" (`InteractiveAppMockup.tsx:34-38`); "Aplicativo web (PWA) para Android e iPhone" (`Secoes.tsx:268-271`). O sistema avisa: "Este navegador não tem Bluetooth. Use Chrome ou Edge no computador ou Android" e "…não tem ligação por cabo USB. Use Chrome ou Edge no computador" (`ScaleContext.tsx:441, 570-572`). Marcas tratadas no código: Tru-Test, Gallagher e Coimma (`ScaleContext.tsx:65-113`).
- **Hoje:** quem tem iPhone ou balança de outra marca descobre a limitação depois de assinar.
- **Deveria:** a landing dizer exatamente o que conecta e onde.
- **Correção:** acrescentar no demonstrativo e na FAQ: "Balança e bastão por Bluetooth: Tru-Test, Gallagher e Coimma, em Android ou computador com Chrome/Edge. No iPhone a pesagem é digitada." Criar pergunta "Quais balanças e bastões funcionam?".
- **Verificar:** leitura do texto; teste com iPhone em `/bovinocultura/pesagem`.

#### LAND-06 — Textos públicos prometem "colheita" e "todos os processos do campo"; não há módulo de agricultura

- **Severidade:** P1 · **Tipo:** conteúdo (promessa falsa) · **[confirmado no código]**
- **Evidência:** "Acompanhe rebanho, frota, finanças e **colheita** em tempo real" (`SystemSettingsContext.tsx:91-92, 236-238`; `Login.tsx:80`; `LoginSettingsPage.tsx:445`); "Uma plataforma. Todos os processos do campo." (`Secoes.tsx:111`). As rotas não têm lavoura (`src/routes/*`: admin, bovinocultura, compras, estoque, financeiro, frota, mercado, vendas).
- **Correção:** login: "Acompanhe rebanho, pastos, estoque, máquinas e financeiro em um só painel."; módulos: "Uma plataforma para a fazenda de gado de corte."
- **Verificar:** `/login` e seção Módulos.

#### LAND-07 — O pedido de contato só é gravado numa tabela; ninguém é avisado

- **Severidade:** P1 · **Tipo:** regra de negócio (conversão) · **[confirmado no código]**
- **Evidência:** `LeadFormSection.tsx:71-77` faz `insert` em `saas_leads`; os únicos outros usos da tabela são a lista do painel SaaS (`useSaaSAdminLeads.ts:13-43`). Não há função de servidor nem gatilho de notificação (busca por `saas_leads` em `supabase/functions` e migrações só achou validação e limite). O celular é opcional (`LeadFormSection.tsx:284-312`).
- **Hoje:** o visitante lê "Retornaremos em breve"; o retorno depende de alguém abrir o painel SaaS. Sem telefone, o contato vira e-mail, pouco usado no campo.
- **Deveria:** aviso imediato ao comercial e dado suficiente para qualificar.
- **Correção:** gatilho ou Edge Function ao inserir em `saas_leads` que envie e-mail/WhatsApp ao comercial e crie notificação no painel SaaS; tornar celular obrigatório; acrescentar UF/município e sistema (cria, recria, engorda a pasto, confinamento, ciclo completo); após enviar, oferecer "Continuar a conversa no WhatsApp" quando houver número.
- **Verificar:** enviar um lead de teste e medir em quanto tempo o comercial fica sabendo.

#### LAND-08 — A página não mostra nenhuma tela real do sistema

- **Severidade:** P1 · **Tipo:** conteúdo (conversão) · **[confirmado no código]**
- **Evidência:** tudo é desenhado no código com números de exemplo (`PainelDemo.tsx`, `InteractiveAppMockup.tsx`); "Ver o sistema por dentro" leva à simulação (`HeroSection.tsx:135-138`); "Ver módulo completo no ERP →" leva ao cadastro (`InteractiveAppMockup.tsx:767-780`); a única captura (`public/dashboard-v12.png`, de maio/2026) é usada só como imagem de compartilhamento. O admin só liga/desliga o demonstrativo; as variações de vídeo e imagem previstas em `LandingPage.tsx:150-155` não têm campo em `LandingPageSettings.tsx`.
- **Deveria:** capturas reais (pesagem em lote no celular, ficha do animal, painel, DRE, romaneio) e um vídeo curto gravado no curral.
- **Correção:** seção "Telas do sistema" com 5–6 capturas reais em WebP com `loading="lazy"`; renomear o link para "Criar conta e ver o módulo"; expor no admin a escolha simulador/vídeo/imagem; atualizar a imagem de compartilhamento.
- **Verificar:** comparar a landing com as telas reais.

#### LAND-09 — Falta dizer para quem é: cria, recria, engorda, confinamento, ciclo completo

- **Severidade:** P1 · **Tipo:** conteúdo / lacuna frente ao mercado · **[confirmado no código]**
- **Evidência:** nenhuma seção ou pergunta trata do sistema de produção (`Secoes.tsx`, `FAQSection.tsx:21-70`). O produto já tem o conceito (`components/Onboarding/SistemaProducao.tsx`, `sistemasProducao.ts`).
- **Hoje:** o criador não vê estação de monta, prenhez e desmama; o confinador não vê trato, leitura de cocho e fechamento. Faltam os termos lotação (UA/ha), desfrute, taxa de prenhez, peso à desmama, dias de cocho.
- **Correção:** seção "Para a sua fazenda" com abas Cria · Recria e engorda a pasto · Confinamento · Ciclo completo, cada uma com 4–5 rotinas e os indicadores que o sistema entrega, reaproveitando `sistemasProducao.ts`.
- **Verificar:** leitura por um pecuarista de cada sistema.

#### LAND-10 — Resíduos visuais e de texto com "cara de IA"

- **Severidade:** P2 · **Tipo:** conteúdo / acabamento · **[confirmado no código]**
- **Evidência e correção por item:**
  - Frase vazia na chamada final "Pronto para transformar a gestão da sua fazenda?" com brilho pulsante atrás (`FAQSection.tsx:258-302`) → "Comece pelo seu próximo manejo" e remover o `glow-pulse`.
  - "Cotações inteligentes sem planilhas manuais" (`InteractiveAppMockup.tsx:369`) → "Compare as cotações lado a lado e aprove a compra".
  - Roxo `#8b5cf6` na aba Compras e degradês (`InteractiveAppMockup.tsx:187-188, 376, 552`) → cores da marca, chapadas.
  - Classe `glass-card` com `backdropFilter: blur(20px)` no formulário de contato (`LeadFormSection.tsx:209-219`) → superfície chapada.
  - Emojis como ícone de reserva (`Secoes.tsx:44-90`, `InteractiveAppMockup.tsx:31, 145, 257, 366`; aparecem quando o título do admin não casa com `iconeDoModulo`) → ícone genérico de traço.
  - Número de exemplo com cara de estatística: "Taxa de Conciliação Automática 94,7%" (`InteractiveAppMockup.tsx:355-360`) → remover.
  - Marcas reais em exemplos: "Nutrien Rural", "Trator JD 8R #04" (`InteractiveAppMockup.tsx:161, 456`) → nomes neutros.
  - "tauze://erp/.../live" e selo "AO VIVO" sobre dados simulados, escondidos por CSS frágil (`InteractiveAppMockup.tsx:624-675`; `LandingVisual.css` final) → remover do JSX.
  - Caixa alta: "FALAR COM ESPECIALISTA", "ENVIANDO INFORMAÇÕES...", "DEMONSTRATIVO INTERATIVO", "PERGUNTAS FREQUENTES", "FALE CONOSCO", "CURRAL & GMD" → caixa de frase.
  - Jargão: "Planos flexíveis para a escala do seu negócio", "oferta comercial ideal", "Carregando ofertas comerciais..." (`PricingSection.tsx:41-45, 62`) → "Planos e preços", "Carregando os planos…".
- **Verificar:** revisão visual nos dois temas em rota separada, como o dono prefere.

#### LAND-11 — Datas do demonstrativo fixas e já vencidas

- **Severidade:** P2 · **Tipo:** conteúdo · **[confirmado no código]**
- **Evidência:** "Previsão Abate 12/07/2026" (`InteractiveAppMockup.tsx:92`; hoje é dez/2026); "dezembro · todas as fazendas" e eixo "jul…dez" fixos (`PainelDemo.tsx:102, 290`); datas "22/05" (`InteractiveAppMockup.tsx:275-283`).
- **Correção:** calcular a partir de `new Date()` (mês corrente, seis meses anteriores, previsão = hoje + 100 dias).
- **Verificar:** abrir a página em meses diferentes.

#### LAND-12 — Rodapé pobre e com links repetidos

- **Severidade:** P2 · **Tipo:** conteúdo / bug · **[confirmado no código]**
- **Evidência:** os 7 nomes de módulo apontam todos para `#modulos` (`FooterSection.tsx:110-132`); não há Entrar, Planos, FAQ, Contato, telefone, cidade nem CNPJ; fontes de 10–12 px.
- **Correção:** três colunas (Produto, Empresa, Atendimento) com razão social, CNPJ, cidade/UF, WhatsApp, e-mail, horário, Termos, Privacidade e cookies; texto mínimo de 13 px.
- **Verificar:** leitura no celular.

#### LAND-13 — SEO: jargão na descrição, três fontes de meta e URL canônica opcional

- **Severidade:** P2 · **Tipo:** SEO · **[confirmado no código]**
- **Evidência:** description "…ERP **multi-tenant** para fazendas…" (`index.html:9`, repetida no JSON-LD `:48`); `og:title` "Gestão Agropecuária Inteligente" (`index.html:22`); palavras-chave padrão "rfid pecuaria, controle frota agricola" (`SystemSettingsContext.tsx:220-222`); description e keywords são regravadas em dois lugares (`SystemSettingsContext.tsx:303-321` e `LandingPage.tsx:80-98`), também para quem está logado; canonical, `og:url`, sitemap e linha `Sitemap:` só existem com `VITE_SITE_URL` (`vite.config.ts:20-63`), sem trava de build; `public/` não tem `sitemap.xml`; respostas da FAQ só entram no DOM ao abrir (`FAQSection.tsx:234-243`); JSON-LD com `price: "0"`.
- **Correção:** description: "Sistema para fazenda de gado de corte: pesagem e GMD, sanidade com carência, lotes e pastos, estoque, máquinas, financeiro e custo por arroba. Funciona no curral sem sinal. Teste 14 dias grátis."; `og:title` igual ao `<title>`; tornar `VITE_SITE_URL` obrigatória no build de produção; uma só fonte de meta (o hook `useMetaDaRotaPublica`); FAQ com `<details>` ou resposta no DOM com `hidden`; JSON-LD com as ofertas reais.
- **Verificar:** Rich Results Test e inspeção de `dist/index.html`, `dist/sitemap.xml`, `dist/robots.txt`.

#### LAND-14 — Peso desnecessário para quem só visita

- **Severidade:** P2 · **Tipo:** desempenho · código **[confirmado]**; tamanhos **[hipótese a testar ao vivo]**
- **Evidência:** fontes por `@import` de Google Fonts em dois CSS, com Inter pedida duas vezes (`index.css:1`, `LandingPage.css:1`); `framer-motion` só para animar o formulário e o botão do WhatsApp (`LeadFormSection.tsx:2`, `FloatingWhatsApp.tsx:3`); `lucide-react` para um ícone (`FloatingWhatsApp.tsx:2`); o service worker é registrado para todo visitante (`main.tsx:29`) e pré-carrega todo o build (`vite.config.ts:91-94`, `sw.ts:23`), incluindo o ERP inteiro.
- **Correção:** hospedar as fontes (woff2, `font-display: swap`, `preload` da principal); trocar `motion.*` por CSS; registrar o service worker só depois do login ou tirar da precache os pedaços pesados (PDF, Excel, gráficos, mapas) e deixá-los em cache sob demanda.
- **Verificar:** `ANALYZE=1 npm run build`; aba Rede em visita anônima com 3G.

#### LAND-15 — Acessibilidade da landing

- **Severidade:** P2 · **Tipo:** acessibilidade · **[confirmado no código]**
- **Evidência:** botão flutuante do WhatsApp sem nome acessível (`FloatingWhatsApp.tsx:22-48`); campos do formulário com `outline: 'none'` e foco só pela cor da borda (`LeadFormSection.tsx:244, 274`); abas do demonstrativo são `<button>` sem `role="tab"`/`aria-selected` (`InteractiveAppMockup.tsx:594-608`); botão de pausa com símbolos "▶/❚❚" (`TickerSection.tsx:38`); textos de 9–11 px no demonstrativo; login e cadastro sem `<h1>` (`TelaPublica.tsx:82`); mensagem do WhatsApp fixa "sistema Tauze" em vez de `system_name` (`FloatingWhatsApp.tsx:16-18`).
- **Correção:** `aria-label="Falar no WhatsApp (abre em nova aba)"`; `:focus-visible` com contorno de 2 px nos campos; papéis de aba; mínimo de 12 px; `h1` nas telas públicas.
- **Verificar:** navegar só com Tab; Lighthouse Acessibilidade ≥ 95; leitor de tela.

#### LAND-16 — Manifesto do PWA: atalhos quebrados, arquivo duplicado, sem ícone para iPhone

- **Severidade:** P2 · **Tipo:** bug · **[confirmado no código]**
- **Evidência:** atalhos para `/pecuaria/animais` e `/financeiro/contas-pagar` (`vite.config.ts:141-154`); as rotas reais são `/bovinocultura/animal` e `/financeiro/pagar`. `public/manifest.webmanifest` aponta para `favicon.ico`, que não existe em `public/`. `index.html` não tem `apple-touch-icon`. Não há tratamento de `beforeinstallprompt` nem instrução de instalação, embora a landing prometa "Instala no celular".
- **Correção:** corrigir as URLs e trocar por atalhos de campo ("Pesagem" → `/bovinocultura/pesagem`, "Modo Campo" → `/bovinocultura/campo`, "Contas a pagar" → `/financeiro/pagar`); apagar `public/manifest.webmanifest`; adicionar `<link rel="apple-touch-icon" href="/pwa-192x192.png">`; criar botão "Instalar no celular" com passo a passo para iPhone.
- **Verificar:** instalar em Android e iPhone e tocar nos atalhos.

#### LAND-17 — Letreiro só com dólar e euro

- **Severidade:** P2 · **Tipo:** conteúdo · **[confirmado no código]**
- **Evidência:** `useLandingPageData.tsx:27-60` (o próprio código explica que a cotação CEPEA não pode ser republicada); ligado por padrão (`SystemSettingsContext.tsx:67`); a chamada parte do navegador do visitante para `economia.awesomeapi.com.br`, terceiro não citado na Política.
- **Hoje:** a primeira coisa no topo de uma página para pecuarista é câmbio, sem a arroba.
- **Correção:** desligar por padrão; se mantiver, buscar pelo servidor e citar na Política; melhor ainda, usar a faixa para um fato do produto.
- **Verificar:** primeira dobra no celular.

#### LAND-18 — Configurações do admin sem efeito

- **Severidade:** P3 · **Tipo:** bug · **[confirmado no código]**
- **Evidência:** `landing_default_theme` é gravado (`LandingPageSettings.tsx:289, 364`) e nunca lido pela landing (`temaLanding.ts:6-19` usa a escolha do visitante ou o sistema operacional); `landing_mockup_type` e os campos de vídeo/imagem não têm controle no admin.
- **Correção:** usar `landing_default_theme` como reserva em `temaInicial()`, ou remover o campo; expor o tipo de demonstração.

#### LAND-19 — Seção de planos: regras frágeis e pouca informação de preço

- **Severidade:** P2 · **Tipo:** regra de negócio / conteúdo · **[confirmado no código]**
- **Evidência:** plano é escondido se o **nome** contiver "free", "gratis" ou "gratuito" (`useLandingPageData.tsx:105-111`); "ilimitado" é detectado pelos números mágicos 999 e 99999 e a frase sai "Até Ilimitados" (`PricingSection.tsx:126-150`); só preço mensal; sem custo por cabeça; sem dizer o que acontece ao passar do limite de animais; selo "Mais popular (recomendado)" (`PricingSection.tsx:106`).
- **Correção:** usar só `is_public` e `price > 0`; campo explícito de ilimitado (nulo) com texto "Usuários ilimitados"; mostrar preço anual se existir; linha "Passou do limite? Você é avisado e escolhe o plano seguinte; nada é apagado" (conferir a regra real com o módulo de assinatura); selo "Mais escolhido" apenas se for verdade, senão "Recomendado".
- **Verificar:** comparar os cartões com `saas_plans` e com a tela Assinatura & Planos.

#### LAND-20 — Promessas de atendimento dependem de configuração que pode estar vazia

- **Severidade:** P2 · **Tipo:** conteúdo · código **[confirmado]**; estado da configuração **[hipótese a testar ao vivo]**
- **Evidência:** "Atendimento humano por WhatsApp em horário comercial" e "Suporte em PT-BR" são fixos (`Secoes.tsx:272`, `HeroSection.tsx:141`); os botões de WhatsApp somem se `landing_whatsapp` estiver vazio (padrão `''`, `SystemSettingsContext.tsx:71, 210`); a mensagem de erro do formulário manda "fale pelo WhatsApp" sem link (`LeadFormSection.tsx:100`); a Ajuda interna usa o mesmo número (`AjudaPanel.tsx:58-60`).
- **Correção:** mostrar a frase só quando houver número; informar o horário real; transformar a mensagem de erro em link.
- **Verificar:** conferir `system_settings.landing_whatsapp` em produção.

#### LAND-21 — "← Voltar" das páginas legais leva sempre ao login

- **Severidade:** P3 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** `LegalLayout.tsx:26-28` (`<Link to="/login">`), mesmo para quem veio do rodapé da landing ou do cadastro (perdendo o que já digitou, se abrir na mesma aba).
- **Correção:** `navigate(-1)` com reserva em `/`; no cadastro, abrir os termos em nova aba.

#### LAND-22 — Contagem e nomes que não batem com o sistema

- **Severidade:** P3 · **Tipo:** conteúdo · **[confirmado no código]**
- **Evidência:** "9 módulos" inclui "Segurança & Auditoria", "BI & Relatórios" e "LCDPR & Fisco", que no sistema são telas dentro de outros módulos (`Secoes.tsx:44-90`, `Sidebar.tsx:60-254`); o painel de exemplo chama-se "Centro de Comando" (`PainelDemo.tsx:8`, `TelaPublica.tsx:89`), no menu é "Dashboard" e na tela é "Painel"; "Sem telas desnecessárias" (`Secoes.tsx:243`) é frase genérica.
- **Correção:** "8 módulos" com os nomes do menu; um só nome ("Painel da fazenda") em landing, login, menu e tela.

---

### PAINEL EXECUTIVO

#### PNL-01 — A lotação do Painel ignora o período seco; o Painel do rebanho aplica

- **Severidade:** P1 · **Tipo:** regra de negócio · **[confirmado no código]**
- **Evidência:** `kpiCatalog.ts:171-204` usa `capacidade_total` pura; `livestockOverview.ts:284-289` multiplica por `fatorSeca(parametros)` quando `estacaoDoAno()` é seca.
- **Hoje:** na seca o dono vê "pressão adequada" no Painel e "sobrelotado" em Bovinocultura para a mesma fazenda.
- **Deveria:** um só cálculo; na seca vale a capacidade reduzida.
- **Correção:** extrair `capacidadeEfetiva(lotacao, parametros, data)` para `utils/pastagem.ts` e usar nos dois; devolver `parametros` na consulta `lotacao` de `useExecutiveData.ts:228-247`; mostrar "capacidade da seca" no subtítulo.
- **Verificar:** com data de seca, os dois painéis mostram o mesmo percentual.

#### PNL-02 — "Próximo lote a fechar" usa o peso de boi gordo para qualquer lote

- **Severidade:** P1 · **Tipo:** regra de negócio · **[confirmado no código]**
- **Evidência:** `homeCalc.ts:139-191` compara o peso médio de cada lote com `pesoAlvo`; a consulta traz só `lote_id, status, deleted_at` do animal (`useExecutiveData.ts:276-286`) e passa `parametros.pesoBoiGordo` para todos (`:295`). Com peso médio ≥ alvo a tela mostra "Pronto" (`HomeBlocks.tsx:244-246`).
- **Hoje:** um lote de matrizes ou touros com média acima do alvo aparece como "Pronto" para abate; em fazenda de cria o cartão induz a erro.
- **Deveria:** projetar só lotes de recria/engorda/terminação, com o peso-alvo do próprio lote ou por sexo.
- **Correção:** trazer `finalidade`/`categoria`/`sexo` do animal (ou a finalidade do lote), filtrar em `projecaoPorLote`, usar o alvo do lote quando houver; sem lote de engorda, mostrar "Sem lote em engorda".
- **Verificar:** fazenda com lote de vacas de 480 kg e lote de garrotes de 380 kg: só o segundo aparece.

#### PNL-03 — Falha de leitura no financeiro vira "R$ 0" e "nenhuma conta vencida"

- **Severidade:** P1 · **Tipo:** bug · **[confirmado no código]**
- **Evidência:** em `useExecutiveData.ts:330-405` só o DRE verifica erro (`:373`); `contas.error`, `movs.error`, `pagAb.error` e `recAb.error` são ignorados (`(contas.data as any[]) || []`); a faixa de erro do painel não inclui `erros.financeiro` (`ExecutiveDashboard.tsx:175-179`). O mesmo ocorre em `estoque` e `diesel`, que usam `fetchAllRows` (conferir se ele lança erro).
- **Hoje:** com rede instável o dono pode ver saldo zero e "Sem contas vencendo em 7 dias" como se fosse verdade.
- **Deveria:** sem dado, "---" e "Indisponível agora".
- **Correção:** lançar exceção quando qualquer das quatro consultas devolver `error`; incluir `erros.financeiro` na faixa; no cartão Caixa e nas linhas de "Hoje na fazenda", distinguir "0" de "não carregou".
- **Verificar:** bloquear `contas_pagar` no DevTools e recarregar.

#### PNL-04 — O painel padrão não responde às primeiras perguntas do dono

- **Severidade:** P1 · **Tipo:** lacuna frente ao mercado / usabilidade · **[confirmado no código]**
- **Evidência:** padrão com 4 cartões: `['rebanho','gmd','lotacao','caixa']` (`kpiCatalog.ts:522`); o cartão Rebanho mostra só o total (`kpiCatalog.ts:86-107`), sem categoria nem era; "Valor do Rebanho a Mercado" e "Boi Gordo" existem mas ficam fora do padrão; a escolha de cartões está em Administração (`SystemSettingsTab.tsx:942`), sem botão no painel; os textos mandam ao "Studio", nome que não existe na interface (`kpiCatalog.ts:143`, `HomeBlocks.tsx:298`).
- **Deveria:** de cara, rebanho por categoria (vacas, novilhas, bezerros e bezerras, garrotes, bois, touros), arrobas em estoque e valor a mercado, cotação, GMD, lotação, caixa e contas da semana.
- **Correção:** padrão com 8 cartões (`rebanho`, `valor_rebanho`, `preco_arroba`, `gmd`, `lotacao`, `caixa`, `ebitda`, `mortalidade`), com perfis prontos por sistema de produção (cria acrescenta prenhez e ECC; confinamento acrescenta custo por @); bloco "Rebanho por categoria" (cabeças, peso médio, @) reaproveitando `utils/valorRebanho.ts` e `utils/inventarioCategorias.ts`; botão "Personalizar indicadores" no cabeçalho; trocar "Studio" por "Administração › Configurações › Indicadores".
- **Verificar:** conta nova com rebanho importado.

#### PNL-05 — O painel baixa tabelas inteiras para o navegador a cada 5 minutos

- **Severidade:** P1 · **Tipo:** desempenho · código **[confirmado]**; impacto real **[hipótese a testar ao vivo]**
- **Evidência:** 16 consultas com `refetchInterval: 5 * 60_000` (`useExecutiveData.ts:162-167`); `fetchAllRows` em pesagens de 150 dias (`:270-289`), todos os animais ativos para o valor do rebanho (`:580-590`), todos os produtos (`:416-426`), todos os eventos reprodutivos com ECC (`:723-736`) e, na prenhez, todos os eventos reprodutivos (`livestockOverview.ts:203-221`); Visão Global sem permissão global multiplica as chamadas por fazenda (`:128-134, 177-180`).
- **Hoje:** numa fazenda de 5–20 mil cabeças são dezenas de milhares de linhas no celular, repetidas com o app aberto.
- **Deveria:** agregação no servidor, uma chamada por bloco.
- **Correção:** RPC única `get_painel_executivo(p_tenant, p_fazendas[])` que devolve os agregados (série semanal, projeção por lote, valor do rebanho por categoria, ECC, estoque, diesel, títulos); até lá, subir o intervalo para 15 min, pausar com a aba oculta (`refetchIntervalInBackground: false`) e não recarregar com conexão medida (`navigator.connection.saveData`).
- **Verificar:** aba Rede em `/painel` com o maior cliente: número de requisições, KB e tempo até o último cartão.

#### PNL-06 — Mortalidade única para o rebanho todo e baseada na data de digitação

- **Severidade:** P2 · **Tipo:** regra de negócio · **[confirmado no código]**
- **Evidência:** rebanho inicial contado por `created_at <= d12` (`useExecutiveData.ts:483-491`), isto é, pela data em que o registro foi criado e não pela entrada/nascimento; uma taxa só, com faixas "≤ 2% baixa, ≤ 4% atenção" (`kpiCatalog.ts:274-288`).
- **Hoje:** quem importou o rebanho há poucos meses tem base inicial zero; a taxa mistura bezerros até a desmama (onde 3–5% é comum) com adultos (onde 1–2% já preocupa).
- **Correção:** usar `data_entrada`/`data_nascimento`; separar "até a desmama" de "desmamados e adultos" com faixas próprias vindas de Configurações › Bovinocultura; para operação com menos de 12 meses, mostrar "desde <data>".
- **Verificar:** conta com importação recente e mortes lançadas.

#### PNL-07 — Cada cartão usa uma definição de "rebanho"

- **Severidade:** P2 · **Tipo:** regra de negócio · **[confirmado no código]**
- **Evidência:** valor do rebanho, ECC, pesagens e meta de GMD filtram `['ATIVO','QUARENTENA']` (`useExecutiveData.ts:282, 586, 730, 761`); a mortalidade conta `['ATIVO','QUARENTENA','EM_EMBARQUE','EM_TRANSITO']` (`:498`), citando a regra do servidor `fn_no_rebanho`.
- **Correção:** constante única `STATUS_NO_REBANHO` em `constants/livestock.ts` alinhada ao servidor, usada em todas as consultas do painel e nos relatórios.
- **Verificar:** com animais "em embarque", cabeças do cartão Rebanho = cabeças do valor do rebanho.

#### PNL-08 — A linha "PESO" do gráfico compara animais diferentes a cada semana

- **Severidade:** P2 · **Tipo:** regra de negócio · **[confirmado no código]**
- **Evidência:** `homeCalc.ts:118-129`: peso médio de todas as pesagens da semana, de qualquer lote; a linha "@" deriva dele.
- **Hoje:** se numa semana pesam bezerros e na outra bois, a linha despenca ou dispara sem que o rebanho tenha mudado.
- **Correção:** trocar por "peso médio do rebanho" (última pesagem de cada animal até o fim da semana) ou filtrar por lote/categoria; título "Ganho de peso (12 semanas)" e botões "GMD · Peso médio · Arrobas".
- **Verificar:** série com pesagens alternadas de categorias.

#### PNL-09 — Clique nos alertas e nas ações rápidas não leva ao ponto certo

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** "Animais em carência" → `/bovinocultura/animal` sem filtro (`HomeBlocks.tsx:72-80`); "Manejos atrasados" → `/bovinocultura/sanidade` sem filtro (`:46-70`); "Itens abaixo do mínimo" → `/estoque/insumo` (`:82-90`); ações rápidas apenas navegam para a lista (`:166-209`).
- **Correção:** parâmetros na URL (`?carencia=1`, `?situacao=atrasado`, `?abaixoMinimo=1`, `?vencimento=vencidas`) lidos pelas telas; ações rápidas com `?novo=1` abrindo o formulário (ou o Modo Campo no celular); "Animais em carência" pode abrir o relatório Carência Vigente.
- **Verificar:** um toque no alerta mostra só os itens do alerta.

#### PNL-10 — "Hoje na fazenda" cobre pouco da rotina

- **Severidade:** P2 · **Tipo:** lacuna · **[confirmado no código]**
- **Evidência:** só 8 linhas (`HomeBlocks.tsx:44-121`). Faltam: contas a **receber** dos próximos 7 dias (só vencidas, `useExecutiveData.ts:359-366`), partos previstos, diagnóstico de gestação a fazer, desmamas, lotes sem pesagem há mais de 60 dias, manutenção vencida (existe em `useFrotaAlerts`), insumos vencendo, aprovações pendentes (existe na sidebar), documentos da frota. A contagem de sanidade soma **linhas** da tabela (`:608-631`); se o manejo for gravado por animal, "350 atrasados" pode ser um único manejo de lote **[hipótese a testar ao vivo]**.
- **Correção:** acrescentar as linhas (escondendo as zeradas e mostrando "Tudo em dia"); contar manejos por protocolo/lote/data.
- **Verificar:** agendar uma vacinação de lote com 300 animais.

#### PNL-11 — Sem filtro de período; "Resultado do Mês" diz pouco na pecuária

- **Severidade:** P2 · **Tipo:** usabilidade / regra de negócio · **[confirmado no código]**
- **Evidência:** janelas fixas por cartão (30 dias, 12 semanas, mês até hoje, 12 meses) (`useExecutiveData.ts:270, 320-322, 448, 473`); resultado do dia 1 até hoje (`:320, 348`).
- **Hoje:** a receita da pecuária vem em poucos embarques; o resultado do mês oscila entre muito negativo e muito positivo.
- **Correção:** seletor "Mês · Trimestre · 12 meses · Ano-safra (jul–jun)" para os cartões financeiros; no cartão, mostrar junto o acumulado de 12 meses.

#### PNL-12 — "Atividades recentes" enche de itens iguais e não mostra o que mais importa

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** 8 últimas linhas de `pesagens`, `sanidade` e `eventos_reprodutivos`, uma por animal (`useExecutiveData.ts:635-715`); sem nascimentos, mortes, compras, vendas/embarques, movimentação de pasto, abastecimentos e baixas financeiras.
- **Correção:** agrupar por sessão ("Pesagem · Lote 3 · 186 animais · média 471 kg"); incluir mortes, nascimentos, entradas, embarques e trocas de pasto; mostrar quem lançou.

#### PNL-13 — Metas fixas no código

- **Severidade:** P2 · **Tipo:** regra de negócio · **[confirmado no código]**
- **Evidência:** prenhez "≥ 80%" (`kpiCatalog.ts:224-225`); ECC "abaixo de 3" e faixas 10%/25% (`:247-259`); mortalidade 2%/4% (`:282-285`).
- **Correção:** ler de `fetchParametrosPecuaria` (já usado no painel), com esses valores como padrão editável.

#### PNL-14 — Textos e rótulos do painel

- **Severidade:** P3 · **Tipo:** conteúdo · **[confirmado no código]**
- **Evidência:** trilha "Dashboard › Painel" (`ExecutiveDashboard.tsx:141-146`); "MODO TV", "ATUALIZAR", "ANÁLISE ESTRATÉGICA" em maiúsculas (`:163-167, 265`); "Performance do Rebanho" (`:219`); "@ de carcaça em pé" (`kpiCatalog.ts:459`); id interno `ebitda` para "Resultado do Mês" (`:323`); "Itens abaixo do estoque mínimo" conta `<=` mínimo (`useExecutiveData.ts:429-431`); texto longo no cartão de custo por @ (`kpiCatalog.ts:432`).
- **Correção:** "Início › Painel da fazenda"; caixa de frase; "Ganho de peso do rebanho"; "@ estimadas (peso vivo × rendimento)"; "no mínimo ou abaixo".

---

### RELATÓRIOS

#### REL-01 — Botão "RELATÓRIOS" do cabeçalho leva a uma rota que não existe

- **Severidade:** P1 · **Tipo:** bug · **[confirmado no código]**
- **Evidência:** `Reports.tsx:235` (`navigate('/bi')`); não há rota `bi` em `App.tsx` nem em `src/routes/*`; cai em `NaoEncontrada`.
- **Correção:** remover o botão (a própria tela já é Relatórios) ou apontar para algo real.
- **Verificar:** clicar no botão.

#### REL-02 — Cabeçalho do PDF e da impressão: fazenda inventada, sem dados do produtor, paginação falsa

- **Severidade:** P1 · **Tipo:** bug / regra de negócio · **[confirmado no código]**
- **Evidência:** `activeFarm?.name || 'Fazenda Tauze Agro'` (`ReportViewer.tsx:90`); em Visão Global `activeFarm` é nulo (`TenantContext.tsx:133-136, 174-180`), então o consolidado sai com um nome de fazenda que não existe; "Página 1 de 1" fixo (`:166`); ícone genérico em vez da marca (`:51-62`); selo "CONFIDENCIAL" (`:70`); "Relatório Analítico de Precisão" (`:66`); "Tauze Intelligence Engine" (`:164`); assinaturas "Responsável Técnico / Emissor" e "Gestor da Unidade" em todo relatório (`:149-160`); sem razão social, CPF/CNPJ, município e sem linha de totais.
- **Hoje:** o documento que vai para o banco, o contador ou o sócio pode levar nome de fazenda falso e não identifica o produtor.
- **Deveria:** cabeçalho com produtor/empresa e CPF/CNPJ, fazenda (ou "Todas as fazendas"), IE, município/UF, relatório, período, filtros, data/hora e usuário; rodapé "Página X de Y"; totais.
- **Correção:** usar o emitente já existente (`definirEmitente`, `utils/export.ts:97-101`); trocar o fallback por "Todas as fazendas"; remover selo e frases de marketing; assinaturas só onde fizer sentido (inventário, romaneio).
- **Verificar:** gerar PDF em Visão Global e em fazenda única.

#### REL-03 — No visualizador a busca não filtra, o botão de filtros não faz nada e não há filtro de negócio

- **Severidade:** P1 · **Tipo:** bug / usabilidade · **[confirmado no código]**
- **Evidência:** com paginação no servidor a `ModernTable` devolve os dados sem filtrar (`ModernTable.tsx:87-90`) e o visualizador passa `onPageChange` com `hideHeader={false}` (`ReportViewer.tsx:456-473`): a caixa "Buscar registros..." aparece e não tem efeito; o botão "Filtros Avançados" não tem `onClick` (`ModernTable.tsx:213-215`); o único filtro real é o período, escolhido antes de abrir o relatório, por um ícone de calendário sem rótulo (`Reports.tsx:273-279`); `ReportFilterModal` filtra o catálogo por etiqueta, não os dados.
- **Hoje:** não dá para tirar "pesagens do Lote 3", "contas a pagar do fornecedor X", "sanidade do pasto Y".
- **Correção:** barra de filtros dentro do `ReportViewer` (período sempre visível + filtros declarados por relatório no catálogo: lote, pasto, categoria, sexo, situação, fornecedor/cliente, conta, centro de custo, máquina), enviados em `filters` aos handlers; busca com debounce no servidor; remover o botão morto.
- **Verificar:** filtrar o GMD por lote e conferir que tabela, resumo e exportação respeitam o filtro.

#### REL-04 — O PDF é uma imagem da tabela inteira (até 10.000 linhas)

- **Severidade:** P1 · **Tipo:** desempenho / bug · código **[confirmado]**; falha em volume **[hipótese a testar ao vivo]**
- **Evidência:** `handleDownloadPDF` carrega todas as linhas e usa `html2pdf.js` com `html2canvas` em `scale: 3` e largura de 1120 px (`ReportViewer.tsx:317-361`); o contêiner oculto monta a tabela inteira (`:481-506`).
- **Hoje:** com alguns milhares de linhas o canvas passa do limite do navegador (PDF em branco, cortado ou travamento, sobretudo no celular); o texto do PDF não é selecionável e o arquivo fica pesado.
- **Correção:** gerar com `jspdf` + `jspdf-autotable`, já presente e com "Página i de N" (`utils/export.ts:106-178`), recebendo as colunas do relatório, cabeçalho do REL-02 e linha de totais; retrato ou paisagem conforme o número de colunas; aposentar o `html2pdf.js`.
- **Verificar:** exportar o Inventário com 3.000 animais no computador e no celular.

#### REL-05 — Relatórios de rotina que faltam

- **Severidade:** P1 · **Tipo:** lacuna frente ao mercado · **[confirmado no código]**
- **Evidência:** catálogo em `catalogo.ts:54-342`. O "Inventário do Rebanho" é uma lista por animal com Brinco, Raça, Sexo, Lote, Peso, Carência e Status (`bovinocultura.ts:1703-2103`), sem categoria, idade/era, pasto ou fazenda.
- **Faltam para o dia a dia e para as obrigações:**
  1. **Saldo do rebanho por categoria e era em uma data** (declaração de rebanho no órgão de defesa do estado, conferência de vacinação, balanço).
  2. **Movimentação do rebanho no período** em lista: nascimentos, compras, transferências, vendas, mortes, com GTA/nota e contraparte (hoje só o resumo de Evolução e Desfrute).
  3. **Ficha do animal** imprimível (pesagens, sanidade, reprodução, movimentações, custo).
  4. **GMD por lote e por pasto** e histórico de pesagens por sessão (handlers `lotes` e `pesagens` existem sem entrada no catálogo).
  5. **Reprodução**: estação de monta, prenhez por lote/touro/protocolo, previsão de partos, intervalo entre partos (handler `reproducao` existe sem entrada).
  6. **Fechamento de confinamento por lote**: dias de cocho, consumo de matéria seca, conversão, GMD, custo da diária, custo da @ produzida, resultado (o atual lista currais).
  7. **Custo da arroba produzida** por lote, fazenda e período (hoje só cartão no painel).
  8. **DRE por fazenda/atividade** e comparativo mês a mês.
  9. **Extrato do item de estoque (kardex)**, **consumo de insumo por lote/centro de custo** e **validades**.
  10. **Sanidade por campanha** (aftosa, brucelose, raiva): vacinados × a vacinar, lote do frasco e validade.
- **Correção:** entradas no catálogo com handlers (reaproveitando os existentes); RPCs agregadas para 1, 6, 7 e 8.

#### REL-06 — A planilha exportada perde zeros, sai como texto e não se identifica

- **Severidade:** P2 · **Tipo:** bug · **[confirmado no código]**
- **Evidência:** `String(val || '')` troca o número 0 por vazio (`utils/export.ts:203`); os valores passam pelo `accessor` já formatados ("R$ 1.234,56", "482,4 kg"), que o Excel trata como texto; o arquivo não traz fazenda, período, data de geração nem totais; `exportToBrazilianCSV` não aplica `neutralizarFormula`, que existe no mesmo arquivo (`:17-26`).
- **Correção:** `val ?? ''`; colunas com `valorBruto` e tipo (número, moeda, data); para "Excel", gerar `.xlsx` com `exportToExcel` (já existe, `:74`) e tipos corretos; três linhas de cabeçalho e uma de totais; aplicar `neutralizarFormula`.
- **Verificar:** exportar Contas a Pagar, somar a coluna de valor no Excel; conferir que saldo 0 aparece como 0.

#### REL-07 — Baixar direto da lista quase não dá retorno

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** o único sinal é `document.body.style.cursor = 'wait'` (`Reports.tsx:119-121, 169`), que no celular não existe; o botão não é desabilitado; não há aviso de sucesso.
- **Correção:** estado por relatório com spinner e `disabled`; `toast.success('Planilha baixada')`.

#### REL-08 — Limite de 10 segundos por relatório e "Tentar novamente" recarrega a página

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** `withTimeoutResilience(..., 10000)` (`useReportData.ts:43-47`); em erro: "Ocorreu um erro ao carregar os dados reais: …" e botão com `window.location.reload()` (`ReportViewer.tsx:450-454`). Comentários no código citam "fallback para mock", mas `getGenericMockData` devolve lista vazia com erro (`utils/resilience.ts:37-45`): não há dado falso.
- **Correção:** 30 s (60 s na exportação); mensagem "O relatório demorou a responder. Verifique o sinal e tente de novo."; botão chamando `refresh()`; limpar os comentários enganosos.

#### REL-09 — "Compartilhar" envia o endereço da tela, não o relatório

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** `handleShare` compartilha `window.location.href` (`/relatorios`) e o texto "Confira o relatório Analítico de Precisão…" (`ReportViewer.tsx:215-236`).
- **Correção:** gerar o PDF e usar `navigator.share({ files: [pdf] })` (WhatsApp do contador, do sócio, do gerente do banco); sem suporte, baixar o arquivo.

#### REL-10 — O visualizador não se ajusta ao celular e não segue o padrão dos diálogos

- **Severidade:** P2 · **Tipo:** usabilidade / acessibilidade · código **[confirmado]**; aparência **[hipótese a testar ao vivo]**
- **Evidência:** `.report-viewer-overlay` com `padding: 40px` e `.viewer-container` com `max-height: 85vh`, sem regra para tela estreita (`ReportViewer.tsx:521-532`; o arquivo só tem `@media print`); sem Esc, sem `role="dialog"`, sem foco preso; os modais de período e de filtros também não tratam Esc (`PeriodSelectorModal.tsx:74-105`, `ReportFilterModal.tsx:38-85`); a tabela não usa `mobileCards`.
- **Correção:** tela cheia abaixo de 768 px; reutilizar o comportamento do `SidePanel` (Esc, foco, ARIA); `mobileCards` na tabela.

#### REL-11 — O download direto corta em 10.000 linhas sem avisar

- **Severidade:** P2 · **Tipo:** bug · **[confirmado no código]**
- **Evidência:** `paginarExportacao` devolve `linhas.slice(0, limite)` (`paginarExportacao.ts:26`); o aviso existe só no visualizador (`ReportViewer.tsx:297-302`), não em `handleDirectDownload` (`Reports.tsx:113-171`).
- **Correção:** devolver `truncado: true` e avisar nos dois caminhos; para relatórios longos, exigir período.

#### REL-12 — Relatórios de "posição de hoje" não aceitam data-base

- **Severidade:** P2 · **Tipo:** regra de negócio · **[confirmado no código]**
- **Evidência:** 19 dos 39 relatórios ficam fora de `RELATORIOS_COM_PERIODO` (`catalogo.ts:346-368`), entre eles Inventário do Rebanho, Posição de Estoque e Contas Bancárias; o Inventário mistura na mesma lista os animais que já saíram (descrição em `catalogo.ts:76`).
- **Hoje:** não se tira o rebanho ou o estoque em 31/12 para balanço e imposto, salvo pelas telas próprias (`/estoque/posicao`, `/bovinocultura/evolucao`).
- **Correção:** parâmetro "Posição em" nos três; no Inventário, filtro de situação com padrão "No rebanho".

#### REL-13 — Textos da tela de relatórios

- **Severidade:** P3 · **Tipo:** conteúdo · **[confirmado no código]**
- **Evidência:** trilha "Tauze Bovinocultura › Relatórios Operacionais" para todos os módulos (`Reports.tsx:224-227`); "Listagem técnica e exportação de documentos da unidade" (`:231`); "NOME DO DOCUMENTO", "METADADOS TÉCNICOS", "ÚLTIMA GERAÇÃO" (`:407-409`); "PREFERIDOS" ao lado de "favorito" (`:382, 398`); "Detalhamento de Registros — Dados paginados em tempo real • Escala Comercial" (`ReportViewer.tsx:447-448`); "Periodo Atual" sem acento em todo cartão (`:438`); "Vendas & CRM" (`Reports.tsx:360`); "Limpar filtros" com ícone "+" (`EmptyState.tsx:51-54`); favoritos e histórico gravam `profiles.settings` a partir de cópia antiga, podendo sobrescrever um ao outro (`Reports.tsx:86-94, 150-158`).
- **Correção:** "Relatórios"; colunas "Relatório · Assunto · Última vez que gerou"; "Favoritos"; remover a legenda técnica; gravar com atualização parcial do JSON no servidor.

---

### USABILIDADE TRANSVERSAL

#### UX-01 — O formulário fecha com Esc ou clique fora sem avisar; Esc ainda descarta o rascunho

- **Severidade:** P1 · **Tipo:** usabilidade (perda de dado digitado) · **[confirmado no código]**
- **Evidência:** `SidePanel.tsx:52-60`: Esc chama `(onCancel ?? onClose)()`; `onCancel` é documentado como o ponto de `clearDraft()` (`:25-26`) e é usado em 52 lugares; clique no fundo chama `onClose()` direto (`:137-141`); em edição não há rascunho (`useFormDraft.tsx:152-155`). Não existe checagem de "alterações não salvas". O ouvinte de Esc fica na janela: com um painel sobre outro, os dois fecham. `SearchableSelect` não trata Esc, então Esc com a lista aberta fecha o formulário inteiro.
- **Hoje:** uma nota de entrada com 20 itens, um cadastro de animal ou uma edição de título se perdem por um Esc de reflexo ou um toque fora do painel.
- **Deveria:** com alteração pendente, perguntar "Sair sem salvar?" (Continuar editando · Sair e guardar rascunho · Descartar).
- **Correção:** prop `dirty` (ou comparação com o estado inicial) no `SidePanel`; Esc, X e clique fora passam por `confirm()`; Esc nunca chama `onCancel` sem confirmar; Esc fecha primeiro o que está por cima (lista aberta, depois o painel do topo).
- **Verificar:** digitar em formulário longo, apertar Esc, clicar fora; repetir em edição.

#### UX-02 — Campo de seleção com busca não funciona pelo teclado e pode fechar sozinho no celular

- **Severidade:** P1 · **Tipo:** usabilidade / acessibilidade · código **[confirmado]**; fechamento ao abrir o teclado do celular **[hipótese a testar ao vivo]**
- **Evidência:** `SearchableSelect.tsx` não tem `onKeyDown` (sem setas, Enter, Esc) nem `role="combobox"`/`listbox`/`aria-*`; fecha em **qualquer** rolagem fora da lista (`:71-78, 82`), e focar um campo no celular costuma rolar a página; todas as instâncias usam o mesmo id `searchable-select-portal` (`:64, 73`). O `AsyncSearchableSelect` também não tem teclas.
- **Hoje:** o escritório não lança pelo teclado; no celular a lista pode sumir assim que o teclado abre.
- **Correção:** padrão combobox (setas, Enter, Esc, Tab, `aria-activedescendant`); fechar por rolagem só quando o campo sair da área visível; id único (`useId`); no celular, abrir a lista como folha inferior de tela cheia com busca no topo.
- **Verificar:** lançar uma conta a pagar só com o teclado; escolher lote num Android de 6" dentro do painel.

#### UX-03 — Campos de número, peso e dinheiro sem padrão brasileiro único

- **Severidade:** P1 · **Tipo:** usabilidade · contagem **[confirmado no código]**; comportamento por navegador **[hipótese a testar ao vivo]**
- **Evidência:** 411 `type="number"` contra 93 `inputMode="decimal"`; não existe componente de moeda ou número; valor em `type="number" step="0.01"` (`TransactionForm.tsx:407-408`); peso com `step="0.1"` (`WeightForm.tsx:1205-1206`); nenhum `onWheel` no projeto; setas escondidas por CSS (`index.css:3762-3771`).
- **Hoje:** dinheiro sem separador de milhar; "1.500,00" não é aceito num campo `number`; o comportamento de vírgula e ponto muda conforme o navegador; a roda do mouse pode alterar o valor de um campo focado.
- **Correção:** criar `CampoNumero` e `CampoMoeda` (`type="text"`, `inputMode="decimal"`, máscara pt-BR, casas por tipo: peso 1, GMD 3, R$ 2, litros 2; colar "1.234,56"; `enterKeyHint="next"`); migrar por módulo, começando por pesagem, abastecimento, contas a pagar/receber e nota de entrada.
- **Verificar:** digitar "1.500,00", "1500,5" e "1500.5" em Chrome/Android, Safari/iPhone e desktop; rolar a roda do mouse com o campo focado.

#### UX-04 — O menu não segue a rotina de quem usa todo dia

- **Severidade:** P1 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** ordem: Dashboard, Aprovações, **Administração**, **Mercado**, Bovinocultura, Máquina & Frota, Compra & Cotação, Venda & CRM, Estoque, Financeiro & Banco, Relatórios (`Sidebar.tsx:60-254`); Bovinocultura com 14 subitens e Estoque com 11; no celular a navegação é só a gaveta (`Layout.tsx:95-104`); "Preparar para o campo" e o seletor de fazenda ficam no fim da gaveta (`Sidebar.tsx:620-727`); nomes: "Dashboard", "Venda & CRM", "Compra & Cotação", "Máquina & Frota" (singular), "Contratos & Hedge", "Calculadora de Base", "Modo Campo" × "Tela de campo (celular)", "Visão Global" × "Unidades" × "Fazenda ativa", "Painel" repetido em cinco módulos com rotas `/intelligence`.
- **Hoje:** para pesar, o capataz abre a gaveta, expande Bovinocultura e procura "Pesagens & GMD" entre 14 itens: três toques e rolagem.
- **Correção:** (1) ordem por frequência: Início, **Campo** (Modo Campo, Pesagem, Sanidade, Trato/Cocho, Movimentar, Abastecimento), Rebanho, Pastos, Estoque, Compras, Vendas, Financeiro, Máquinas, Mercado, Relatórios e, por último, Administração; (2) barra inferior fixa no celular: Início · Campo · Lançar (+) · Pendências · Menu; (3) fazenda ativa e "Preparar para o campo" no topo; (4) renomear: "Início", "Vendas", "Compras", "Máquinas", "Financeiro", "Todas as fazendas"; (5) menu por perfil: vaqueiro/capataz abre direto no Modo Campo.
- **Verificar:** contar toques do login até "pesagem salva" no celular, com perfil de capataz.

#### UX-05 — Resposta antiga da API pode ser servida sem aviso quando a rede está lenta

- **Severidade:** P1 · **Tipo:** bug · **[hipótese a testar ao vivo]** (mecanismo confirmado no código)
- **Evidência:** `sw.ts:45-60`: `NetworkFirst` para `supabase.co/rest/` com `networkTimeoutSeconds: 10` e validade de 5 min; a chave do cache é a URL (sem considerar o usuário). O cache é apagado ao sair (`limparCachesDeLeitura.ts:16`).
- **Risco:** com sinal fraco, depois de salvar, a lista recarrega; se a rede passar de 10 s, o service worker devolve a lista de antes do lançamento. O usuário não vê o que acabou de salvar e lança de novo: duplicidade em pesagem, abastecimento ou título.
- **Correção:** tirar a API do cache do service worker (deixar React Query + `offlineCache`, que avisa "usando dados salvos em…"), ou restringir a uma lista de consultas de referência e sinalizar na interface quando a resposta veio do cache.
- **Verificar:** DevTools com rede "Slow 3G" e atraso: salvar um abastecimento e ver se a lista volta sem ele.

#### UX-06 — CAIXA ALTA forçada e estética de "vidro" em todo o sistema

- **Severidade:** P2 · **Tipo:** usabilidade / acabamento · **[confirmado no código]**
- **Evidência:** `.primary-btn` e `.glass-btn` com `text-transform: uppercase` (`index.css:392, 445`); 516 ocorrências de `uppercase` em CSS/TSX; `.glass-btn` com `backdrop-filter: blur(12px)` (`:433-435`); 16 `backdrop-filter` e 10 degradês em `index.css`; painéis e diálogos com fundo desfocado (`SidePanel.tsx:149`, `ConfirmContext.tsx:144`).
- **Hoje:** tudo em maiúsculas cansa e nivela a hierarquia; o desfoque pesa em celular simples.
- **Correção:** remover `uppercase` dos botões e rótulos (manter só em etiquetas curtas); renomear `.glass-btn` para `.btn-secundario` sem desfoque; fundo sólido com opacidade.
- **Verificar:** comparar antes e depois; medir rolagem num Android de entrada.

#### UX-07 — Três filas offline e três avisos diferentes

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** (1) fila genérica `OfflineSyncContext`, que descarta após 5 falhas (`:134-138`) e hoje só alimenta a faixa `OfflineSyncBanner` (nenhuma tela usa `addToQueue`); (2) `offlineJobs` com o botão "N aguardando envio" (`OfflineJobsIndicator.tsx`); (3) fila própria da Frota (`pages/Fleet/utils/filaOffline`, `useFilaPendencias.ts:124`). A faixa mostra o ícone de "sem sinal" mesmo dizendo "Você está online" e usa "operação(ões) pendente(s)" (`OfflineSyncBanner.tsx:61-67`); depende de `navigator.onLine`, que o próprio código considera pouco confiável (`OfflineJobsContext.tsx:39`).
- **Correção:** uma central "Pendências de envio" (a do `OfflineJobsIndicator`) recebendo também a fila da Frota; aposentar a fila genérica; estado de conexão por tentativa real ao servidor; textos: "Sem sinal. Seus lançamentos ficam guardados neste aparelho." e "3 lançamentos aguardando envio".
- **Verificar:** modo avião: pesar, abastecer, voltar o sinal e observar os avisos.

#### UX-08 — Tabela padrão: paginação limitada, sem ordenação e rolagem lateral no celular

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** a paginação mostra só as páginas 1 a 5 e a última (`ModernTable.tsx:374-396`): na página 7 de 40 nenhum número fica marcado e não se pula para o meio; ordenação existe, mas só 1 das 75 tabelas usa `onSort`; 58 das 75 não usam `mobileCards`; linhas clicáveis sem foco de teclado (`:294-298`); caixa "selecionar tudo" compara com todas as linhas e não com as selecionáveis (`:233-235`); botões de página sem `aria-label`.
- **Correção:** janela deslizante de páginas com campo "ir para"; seletor de itens por página (25/50/100); ordenação em data, valor, nome e peso nas listas principais; `mobileCards` como padrão; `tabIndex`/Enter nas linhas.
- **Verificar:** lista de animais com 2.000 registros, no celular e no desktop.

#### UX-09 — Ajuda some no celular, cobre 5 módulos e não há guia de primeira vez

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** o botão de ajuda é escondido abaixo de 768 px (`Header.css:299-304`) e a sidebar não tem item de ajuda; artigos só para admin, bovinocultura, estoque, financeiro e início (`public/ajuda/`); nas demais telas: "Sem artigo para esta tela ainda." (`AjudaPanel.tsx:116`); o painel de ajuda não fecha com Esc; não há tour.
- **Correção:** item "Ajuda e suporte" na gaveta; artigos por tela (campo, pesagem, sanidade, trato, frota, compras, vendas, mercado, relatórios, offline) com passo a passo; dica de primeira visita nas telas de campo; vídeos de um minuto.
- **Verificar:** abrir a ajuda no celular em `/frota/campo`.

#### UX-10 — O Copilot é uma fachada

- **Severidade:** P2 · **Tipo:** conteúdo (risco de promessa falsa) · **[confirmado no código]**
- **Evidência:** resposta fixa por `setTimeout`: "Entendi! Processando sua solicitação… Em breve trarei resultados detalhados." (`GlobalCopilot.tsx:108-117`); saudação fala em módulo "já conectado ao meu sistema" (`:67`); sugestões citam Agricultura, "Runway", "Saving" (`:7-57`). Está desligado por padrão (`Layout.tsx:223-224`) e a landing não promete IA.
- **Correção:** remover o componente do pacote até existir servidor; se for construir, começar por perguntas com resposta determinística ligadas aos relatórios. Nunca ligar a variável em produção como está.
- **Verificar:** confirmar que `VITE_COPILOT_ENABLED` não está definida no ambiente de produção.

#### UX-11 — Rascunho automático: não sobrevive ao fechamento do app, volta sem pedir e ignora a fazenda

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** `useFormDraft` grava em `sessionStorage` (`useFormDraft.tsx:159, 293-297`), que se perde quando o celular encerra o app; a chave leva o tenant mas não a fazenda nem o usuário; ao reabrir "Novo", o formulário já vem preenchido e o único aviso é um toast de 8 s com emoji (`:192-271`); convive com outro mecanismo (`usePersistentState`, com cópia na nuvem em `user_drafts`).
- **Risco:** salvar um lançamento "novo" com data, peso ou valor de um rascunho antigo, ou com lote/pasto de outra fazenda.
- **Correção:** `localStorage`/IndexedDB com chave `tenant:fazenda:usuário:formulário` e validade de 7 dias; ao abrir, perguntar no próprio formulário: "Há um rascunho de 14:32. Continuar ou começar do zero?"; descartar rascunho de outra fazenda; um só mecanismo.
- **Verificar:** começar um animal na Fazenda A, trocar para a B e abrir "Novo animal".

#### UX-12 — Foco de teclado e nomes acessíveis incompletos

- **Severidade:** P2 · **Tipo:** acessibilidade · **[confirmado no código]**
- **Evidência:** `index.css` só define foco para campos (`:530, 2010, 2395`), com `outline: none` em 7 pontos e nenhum `:focus-visible` global para botões e links (12 ocorrências no projeto, quase todas na landing; 69 `outline: none`); botões só com ícone e `title` (`Header.tsx:96-115`, `SidePanel.tsx:275-286`, `ExportDropdown.tsx:28-34`, `ModernTable.tsx:154-192`); menu do usuário é `<div onClick>` sem papel nem teclado (`Header.tsx:119-123`); caixas de seleção sem rótulo.
- **Correção:** regra global `:focus-visible { outline: 2px solid hsl(var(--brand)); outline-offset: 2px }`; `aria-label` nos botões de ícone; menu do usuário como `<button aria-haspopup="menu">`; conferir contraste do texto secundário nos dois temas.
- **Verificar:** percorrer uma tela de lançamento só com Tab; axe DevTools.

#### UX-13 — Atalhos pouco descobríveis e dois "modos" parecidos

- **Severidade:** P2 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** atalhos Alt+1…9, Alt+N, Alt+P, Alt+T sem tela que os liste (`App.tsx:217-234`); Alt+F ("Modo Kiosk") é tratado no `Layout` sem ignorar campos de texto (`Layout.tsx:64-76`), diferente de `useGlobalShortcuts`, que ignora; "Modo Kiosk" no cabeçalho e "MODO TV" no painel (`Header.tsx:105-109`, `ExecutiveDashboard.tsx:158-164`).
- **Correção:** lista de atalhos na Ajuda e na busca global (tecla "?"); Alt+F pelo mesmo hook; um só "Modo tela cheia".

#### UX-14 — Painel de formulário: rótulos padrão e risco de clique duplo

- **Severidade:** P2 · **Tipo:** usabilidade · rótulos **[confirmado no código]**; duplicidade **[hipótese a testar ao vivo]**
- **Evidência:** rótulo padrão "Salvar Alterações" também em inclusão e "Processando..." (`SidePanel.tsx:37, 324`); dica padrão do botão desabilitado "Resolva os itens sem vínculo antes de salvar" para qualquer formulário (`:47`); o botão primário é `type="button"` (`:311-313`), de modo que os atributos `required` do HTML não são validados pelo navegador; `disabled` depende de o formulário passar `loading`: 30 dos 131 arquivos com `SidePanel` não passam (entre eles `ChargeForm`, `TenantForm`, `BatchWeightModal`, `RomaneioEmbarqueModal`, `AnimalImportModal`, `ProtocolForm`, `TemplateForm`, `RuleFormModal`; alguns usam rodapé próprio); `document.body.style.overflow = 'unset'` ao fechar um painel interno libera a rolagem do fundo com o externo aberto (`:107-117`).
- **Correção:** `submitLabel` obrigatório no padrão verbo + objeto ("Salvar pesagem", "Lançar conta", "Registrar abastecimento"); "Salvando…"; dica vazia por padrão; trava interna contra reentrada no `SidePanel` (ignorar cliques enquanto a promessa do `onSubmit` não resolve); contador de painéis abertos para a rolagem.
- **Verificar:** duplo toque rápido em "Salvar" nos formulários listados e conferir se grava dois registros.

#### UX-15 — PWA: instalação sem orientação e pré-carga pesada

- **Severidade:** P2 · **Tipo:** usabilidade / desempenho · código **[confirmado]**; tamanho **[hipótese a testar ao vivo]**
- **Evidência:** não há tratamento de `beforeinstallprompt` nem instrução para "Adicionar à Tela de Início"; a precache inclui todo `js, css, html, ico, png, svg, woff2` até 5 MB por arquivo (`vite.config.ts:91-94`); `municipios-ibge.json` e os artigos `.md` da ajuda ficam fora (não abrem sem sinal); aviso de versão nova com "Depois" que some até a próxima carga (`pwaUpdate.tsx:24-68`).
- **Correção:** cartão "Instale no celular" após o primeiro login (com passo a passo para iPhone); precache só do necessário para o Modo Campo, resto sob demanda; incluir ajuda e municípios; lembrar da atualização pendente na próxima navegação quando não houver formulário aberto.
- **Verificar:** primeira carga com dados móveis medindo MB baixados; instalar em Android e iPhone.

#### UX-16 — Responsividade apoiada em seletores de estilo inline

- **Severidade:** P2 · **Tipo:** bug latente · **[confirmado no código]**
- **Evidência:** `mobile.css:192-251, 351-407`, `LandingPage.css:358-418` e `LandingVisual.css` (trecho final) usam `[style*='grid-template-columns: 1fr 1fr']`, `[style*='width: 220px'][style*='flex-shrink: 0']`, `[style*='padding: 14px 20px'] > div:first-child { display:none }` etc.
- **Hoje:** funciona, mas qualquer mudança de espaçamento num componente quebra o celular sem erro; na landing, elementos são escondidos por posição.
- **Correção:** dar classes aos blocos (`.form-grid-2`, `.passos-lateral`) e remover do JSX o que hoje é escondido por CSS.
- **Verificar:** teste visual em 360, 390 e 768 px após a troca.

#### UX-17 — Tela de carregamento, avisos e título da aba fora do padrão

- **Severidade:** P3 · **Tipo:** acabamento · **[confirmado no código]**
- **Evidência:** tela inicial índigo `#6366f1` com "SINCRONIZANDO SESSÃO SEGURA..." (`App.tsx:153-190`); avisos sempre brancos, também no tema escuro, no canto inferior esquerdo (`App.tsx:491-515`), mesma região da faixa offline (`OfflineSyncBanner.tsx:41-45`); título da aba sempre "Tauze ERP" depois do login (`SystemSettingsContext.tsx:260-263`); emojis em avisos do sistema (`useFormDraft.tsx:196`, `AvisoDadosSalvos.tsx:30`, `pwaUpdate.tsx:66`); texto âmbar claro `#fbbf24` sobre fundo âmbar no tema claro (`AvisoDadosSalvos.tsx:24-28`).
- **Correção:** carregamento com a cor da marca e "Carregando…"; avisos seguindo o tema, no topo no celular; título "Pesagens · Fazenda X · Tauze"; ícones de traço; cor com contraste.

#### UX-18 — Nomes diferentes para a mesma coisa e termos técnicos na tela

- **Severidade:** P3 · **Tipo:** conteúdo · **[confirmado no código]**
- **Evidência:** Painel/Dashboard/Centro de Comando; Visão Global/Unidades/Todas as fazendas; Modo Campo/Tela de campo; rotas `/financeiro/intelligence`, `/admin/intelligence`; "Venda & CRM", "Hedge", "Calculadora de Base", "MFA", "Kiosk", "CRM", "LCDPR" sem explicação; trilha com dica "Dashboard Inicial" (`Breadcrumb.tsx:22`); nomes de módulo do plano diferentes dos do menu, com adaptador (`planoTemModulo`, citado em `catalogo.ts:394-403`).
- **Correção:** glossário único (arquivo `src/constants/rotulos.ts`) usado por menu, trilha, títulos, landing e planos; dica curta para siglas.

#### UX-19 — Mensagens de erro ainda podem sair técnicas

- **Severidade:** P3 · **Tipo:** usabilidade · **[confirmado no código]**
- **Evidência:** o tradutor global cobre os casos comuns (`erroGlobal.ts:10-54`), mas expõe o nome da coluna ("falta preencher o campo obrigatório "data manejo"", `:23-26`); há 241 `toast.error` com `err.message`, e o que não casar com as regras sai em inglês.
- **Correção:** mapa coluna → rótulo; regra final: se a mensagem não for reconhecida e não tiver acento nem palavra em português, mostrar "Não foi possível concluir. Tente de novo; se continuar, fale com o suporte." e registrar o original no Sentry.

#### UX-20 — Pequenos tropeços do padrão comum

- **Severidade:** P3 · **Tipo:** acabamento · **[confirmado no código]**
- **Evidência:** `EmptyState` põe sempre o ícone "+" no botão, inclusive em "Limpar filtros" (`EmptyState.tsx:51-54`); cabeçalho do `SidePanel` sempre escuro `#0f172a` nos dois temas (`SidePanel.tsx:176-184`); aviso de Visão Global repetido em todas as páginas (`Layout.tsx:130-147`); exportação é um ícone de documento sem texto (`ExportDropdown.tsx:28-34`) com "Excel (.CSV)" e "Excel (.xlsx)" lado a lado; cabeçalho de PDF das listas usa as chaves do objeto como títulos de coluna (`utils/export.ts:139-140`).
- **Correção:** ícone opcional no `EmptyState`; cabeçalho do painel com tokens de tema; aviso de Visão Global só nas telas de lançamento; botão "Exportar" com texto e opções "Planilha (Excel)" e "PDF"; `exportToPDF` recebendo colunas com rótulo.

---

## (c) Pontos fortes a preservar

1. **Fila offline do curral** (`lib/offlineJobs.ts`): nunca descarta sozinha, separa "sem rede" de "recusado pelo servidor", idempotência, um usuário por trabalho, trava entre abas, 14 tipos de lançamento, reenvio a cada 30 s. Sustenta de verdade a promessa "sem sinal".
2. **"Preparar para o campo"** e aviso "usando dados salvos neste aparelho em…" (`PrepararParaCampo.tsx`, `AvisoDadosSalvos.tsx`): honesto sobre o que está em cache.
3. **Diálogo de confirmação próprio** (`ConfirmContext.tsx`): foco no botão seguro, Esc cancela, foco preso, vermelho para excluir e para "lançar mesmo assim"; `window.confirm` praticamente eliminado.
4. **Tradutor global de erros** (`lib/erroGlobal.ts`) e mensagens de assinatura em modo consulta.
5. **Painel sem número inventado**: sem dado mostra "---" com o motivo e o próximo passo (`kpiCatalog.ts:62-71`); GMD por dias-animal com descarte de erro de digitação; arroba sempre por rendimento de carcaça; custo por @ não somado entre fazendas; cartões clicáveis e acessíveis (`TauzeStatCard.tsx:79-90`).
6. **Primeiros passos** no painel, gravado por empresa (`PrimeirosPassos.tsx`).
7. **Landing sem prova social falsa**: depoimentos só se cadastrados; selo "Dados de exemplo"; FAQ franca (NF-e transmitida no emissor do cliente, GTA emitida no órgão estadual, o que funciona e o que não funciona sem sinal); WhatsApp só com número cadastrado; planos vindos do banco; cotação CEPEA não republicada.
8. **Estrutura de LGPD**: aviso de cookies com recusa, PostHog condicionado ao aceite, aceite com versão dos termos, anti-robô e limite no formulário, e-mail do encarregado exigido no build.
9. **`SidePanel`** com `role="dialog"`, foco preso, devolução do foco e tela cheia no celular; **gaveta de menu** que fecha ao navegar.
10. **Atualização do PWA por escolha do usuário**, sem recarregar no meio do trabalho (`pwaUpdate.tsx`).
11. **Relatórios**: catálogo só com o que existe, aviso de "posição de hoje", período obrigatório nos de fechamento, exportação paginada que prefere erro a arquivo pela metade, CSV com BOM e ponto e vírgula.
12. **Busca global** (Ctrl+K) por tela, brinco, parceiro, lote, título e máquina.
13. **Divisão de pacotes por rota** e bibliotecas pesadas (PDF, Excel) carregadas só ao exportar (`vite.config.ts:208-226`, `utils/export.ts:1`).
14. **Limpeza de caches ao sair**, preservando a fila de lançamentos (`limparCachesDeLeitura.ts`).

---

## (d) Roteiro de verificação ao vivo

### Desktop (Chrome, 1440 px)

1. **Landing anônima, rede "Fast 3G"**: gravar o carregamento. Observar a troca landing → spinner "Sincronizando Sessão Segura" → esqueleto → landing (LAND-04). Anotar LCP e CLS.
2. **Cookies**: com GA/Pixel de teste no painel SaaS, escolher "Só essenciais" e filtrar a aba Rede por `google` e `facebook` (LAND-01). Repetir em `/painel`.
3. **Código-fonte de `dist/index.html`**: título, description, canonical, og:url, JSON-LD, H1 pré-renderizado; existência de `sitemap.xml` e linha Sitemap no `robots.txt` (LAND-03, LAND-13).
4. **Todos os botões da landing**: cada CTA, os 7 links do rodapé, "Ver módulo completo no ERP", `/cadastro?plan=`, WhatsApp, formulário de contato (enviar e conferir no painel SaaS quem é avisado) (LAND-07, LAND-08, LAND-12).
5. **`/termos` e `/privacidade`**: faixa de minuta, foro, identificação (LAND-02).
6. **Painel com conta nova** (vazio) e com conta populada: estado vazio, "Primeiros passos", os 4 cartões, cliques de "Hoje na fazenda" (PNL-04, PNL-09). Comparar lotação e GMD com `/bovinocultura/dashboard` usando data em mês de seca (PNL-01).
7. **Painel, aba Rede**: número de requisições, KB e tempo; esperar 5 min e ver a recarga (PNL-05). Bloquear `contas_pagar` e recarregar (PNL-03).
8. **"Próximo lote a fechar"** numa fazenda com lote de matrizes (PNL-02).
9. **Relatórios**: botão "RELATÓRIOS" (REL-01); abrir um relatório, digitar na busca, clicar no funil (REL-03); gerar PDF em Visão Global e ler o cabeçalho (REL-02); exportar o Inventário com milhares de animais em PDF (REL-04); abrir o CSV no Excel e somar uma coluna, procurando zeros (REL-06).
10. **Formulários**: nota de entrada ou animal: preencher metade, Esc; preencher de novo, clicar fora; editar um registro, Esc (UX-01). Percorrer só com teclado, incluindo os campos de seleção (UX-02, UX-12). Digitar "1.500,00" em valor; rolar a roda do mouse sobre um campo numérico focado (UX-03). Duplo clique em "Salvar" (UX-14).
11. **Tabela grande**: ir à página 7; ordenar; selecionar tudo (UX-08).

### Celular (Android com Chrome e iPhone com Safari, 360–390 px)

12. **Landing**: primeira dobra (letreiro de câmbio, título, CTA), menu hambúrguer, demonstrativo, planos, formulário, botão do WhatsApp sobre o conteúdo, tema claro e escuro (LAND-10, LAND-15, LAND-17).
13. **Instalar o app** nos dois sistemas; ícone; atalhos do ícone no Android (LAND-16, UX-15).
14. **Rotina do capataz**: do login até "pesagem salva", contando toques; achar "Preparar para o campo" e trocar de fazenda (UX-04).
15. **Sem sinal (modo avião)**: preparar para o campo, pesar um lote, lançar manejo, abastecer; observar os três avisos; voltar o sinal e acompanhar o envio; provocar um "recusado" (peso absurdo) e ver a central de pendências (UX-07).
16. **Rede lenta**: salvar um lançamento e ver se a lista volta sem ele (UX-05).
17. **Campo de seleção dentro do painel**: tocar, ver se a lista continua aberta quando o teclado sobe (UX-02).
18. **Balança/bastão**: tentar conectar no iPhone e no Android (LAND-05).
19. **Relatório no celular**: abrir, rolar a tabela, exportar e compartilhar (REL-09, REL-10).
20. **Ajuda**: procurar o botão no celular; abrir em `/frota/campo` (UX-09).
21. **Rascunho**: iniciar um cadastro, fechar o app pela lista de recentes, reabrir; trocar de fazenda e abrir "Novo" (UX-11).
22. **Teclado numérico e vírgula** em peso, litros e valor nos dois sistemas (UX-03).
