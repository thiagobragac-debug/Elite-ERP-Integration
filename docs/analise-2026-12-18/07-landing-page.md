# 07 — Análise da Landing Page (Tauze ERP)

Data: 2026-12-18. Escopo: `src/pages/LandingPage.tsx`, `src/pages/LandingPage/*`, `src/pages/Legal/*`, `TenantRegistration`, `TrialExpiredScreen`, rotas públicas em `src/App.tsx`, `index.html`, `public/`, migrations de planos/leads/trial. Somente leitura, sem histórico anterior. Não foi feito teste visual ao vivo: achados de mobile/acessibilidade vêm de leitura de código e CSS e precisam de confirmação em aparelho (indicado no critério de aceite).

## 1. Visão do que existe

Rotas públicas (`src/App.tsx:256-293`): `/` (landing quando deslogado, via `RootIndex`, linha 94), `/login`, `/cadastro`, `/termos`, `/privacidade`, `/definir-senha`. Não há `/contato`, `/precos`, `/sobre`, blog nem páginas por módulo. Qualquer rota desconhecida redireciona para `/`.

Ordem da página (`LandingPage.tsx:159-330`):

1. Ticker de cotações (CEPEA boi/milho/bezerro via RPC `get_cotacoes_publicas`; dólar e euro via AwesomeAPI direto do navegador), oculto sem dados.
2. Navbar sticky (Módulos, Demonstrativo, Planos, FAQ, tema claro/escuro, Entrar, Teste Gratuito) e Hero (H1/subtítulo/CTA vêm de `system_settings`; 4 cards flutuantes decorativos; 4 selos de confiança).
3. Grade de 7 módulos (`FeaturesSection`, com fallback do admin `landing_features`).
4. Demonstrativo interativo, vídeo ou imagem (`InteractiveAppMockup`, 775 linhas, simulação com 4 abas), conforme `landing_mockup_type`.
5. "Como funciona" em 4 passos, diferenciais e 4 garantias (`WorkflowSection`).
6. Planos: cartão fixo "Plano Prenhez" (trial) mais os planos de `saas_plans` (`is_public`, preço > 0), campanha com contagem regressiva.
7. Dentro de `FAQSection` (só aparece se `landing_show_faq`): depoimentos (só se cadastrados), FAQ com 5 perguntas, formulário de lead (`saas_leads`), CTA final com WhatsApp.
8. Rodapé, botão flutuante de WhatsApp, aviso de cookies (só quando há GA/Pixel configurado).

Pontos fortes confirmados no código: trial de 14 dias é real e imposto no servidor (`trial_ends_at`, migration `20261222110000`); pós-trial vira somente leitura com exportação de dados (`TrialExpiredScreen.tsx:41-60`); o FAQ sobre offline é específico e honesto (limita ao campo, `FAQSection.tsx:17-19`); FAQ de NF-e admite que não transmite à SEFAZ (linha 34); aceite LGPD no formulário de lead e no cadastro com versão dos termos; honeypot e cooldown de 60 s no lead; GA/Pixel só após consentimento; cotações reais e sem valor fixo; vídeo restrito a YouTube/Vimeo (`LandingPage.tsx:22-32`).

## 2. Achados

Severidades: P0 bloqueia venda/credibilidade ou risco legal; P1 perde conversão relevante; P2 qualidade; P3 polimento.

### LAN-01 — P0 — Promessa de pesagem automática por RFID/bebedouro que o produto não entrega
- Evidência: `InteractiveAppMockup.tsx:28-35` ("Pesagem voluntária com RFID — O animal vai ao bebedouro e o sistema registra o peso automaticamente", "Pesagem por brinco RFID sem parar o rebanho"). No sistema RFID existe só como campo de texto `brinco_eletronico` (`AnimalForm.tsx:43-44`, `BasicInfoSection.tsx:81`); `grep` por rfid/bluetooth/serial/webusb não acha integração com balança, leitor, bastão ou bebedouro. A pesagem real é lançamento manual/em lote (`BatchWeightModal`, `lib/pesagemCampo.ts`).
- Impacto: pecuarista que comprou por isso pede reembolso; risco de propaganda enganosa (CDC art. 37) e quebra de confiança. É a primeira aba do demonstrativo.
- Correção: trocar o título/bullets para o que existe ("Pesagem em lote no curral com fila offline, GMD e previsão de abate; brinco eletrônico cadastrado por animal"). Se houver roadmap de integração com leitor/balança, rotular "em breve".
- Aceite: nenhum texto da landing menciona pesagem automática/bebedouro; revisão cruzada de cada bullet com uma tela real, anexada ao PR.

### LAN-02 — P0 — Formulário de lead, contato e CTA final somem se o admin desligar o FAQ
- Evidência: `LandingPage.tsx:325` renderiza `FAQSection` só com `landing_show_faq`; `LeadFormSection` e a seção `#contato` (CTA com WhatsApp) estão dentro dele (`FAQSection.tsx:199-307`). O botão "Falar com especialista" do bloco de planos aponta para `#lead-contact-form` (`PricingSection.tsx:275`) e fica morto.
- Impacto: um toggle de conteúdo desativa captação de leads sem aviso.
- Correção: separar `LeadFormSection` e CTA final do `FAQSection`; renderizar sempre; depoimentos também independentes.
- Aceite: com `landing_show_faq=false` o formulário e o CTA continuam visíveis e `#lead-contact-form` rola até ele.

### LAN-03 — P0 — Termos e Política com avisos de minuta e campos vazios em produção
- Evidência: `LegalLayout.tsx:27-38` exibe faixa amarela "Minuta em revisão jurídica... precisa ser validado por advogado"; `TermosDeUso.tsx:60` ("foro a ser definido em contrato"); `PoliticaPrivacidade.tsx:~100` mostra "canal ainda não configurado (defina VITE_PRIVACY_EMAIL)" se a variável faltar (o plugin em `vite.config.ts:20` tenta exigir o e-mail no build; confirmar em produção). Nenhuma das duas páginas identifica a empresa (razão social, CNPJ, endereço) nem o encarregado (DPO) por nome. O link "← Voltar" leva a `/login`, não à landing.
- Impacto: cliente B2B com contador/advogado desiste; risco LGPD art. 9 e 41 (identificação do controlador e do encarregado são obrigatórias); sem foro e sem SLA/reembolso/trial nos termos.
- Correção: revisão jurídica, preencher controlador/CNPJ/foro/DPO, remover a faixa, incluir no termo o trial de 14 dias, somente leitura pós-trial, política de reembolso e reajuste; "Voltar" para `/`.
- Aceite: sem texto de minuta; CNPJ, foro e e-mail do encarregado visíveis; versão e data de vigência no topo.

### LAN-04 — P1 — Rastreamento PostHog antes de qualquer consentimento
- Evidência: `main.tsx:22-23` chama `initAnalytics()` para todos; `lib/analytics.ts:76-86` ativa `capture_pageview: true` com `persistence: 'localStorage'` e só respeita DNT. O banner (`LandingPage.tsx:37,332`) aparece só se houver GA/Pixel, e controla só esses dois. A política (`PoliticaPrivacidade.tsx` seção 4) manda o usuário desativar em "Perfil > Preferências", inacessível a visitante. O ticker chama AwesomeAPI de terceiros no carregamento (IP do visitante exposto antes do aceite).
- Impacto: inconsistência entre a política publicada e a prática; exposição LGPD/ANPD.
- Correção: carregar PostHog na landing só com `consent==='all'` (ou modo sem cookie/persistência `memory`); mostrar banner sempre que houver qualquer rastreador; link "Preferências de cookies" no rodapé para revogar; câmbio via RPC/edge cache próprio.
- Aceite: com banner não respondido, nenhuma requisição a posthog/googletagmanager/facebook (verificar na aba Rede); rodapé permite mudar a escolha.

### LAN-05 — P1 — Âncoras da navegação quebradas ("Módulos" e "Demonstrativo")
- Evidência: `HeroSection.tsx:222-227` aponta para `#modulos`, `#demo`, `#planos`, `#faq`. `id="modulos"` está na grade interna do simulador (`InteractiveAppMockup.tsx:579`), e não em `FeaturesSection` (`FeaturesSection.tsx:53`, sem id). `#demo` e `#modulos` não existem se `landing_show_mockup` for falso ou o tipo for vídeo/imagem; `#faq` não existe com FAQ desligado.
- Impacto: o clique em "Módulos" leva para o meio do simulador em vez da lista de módulos; links mortos silenciosos.
- Correção: `id="modulos"` na seção de features; `id="demo"` em todos os modos de mockup; montar o menu só com as seções presentes.
- Aceite: cada item do menu rola ao título da seção correspondente, em todos os modos do admin.

### LAN-06 — P1 — Mensagem do trial contraditória (todos os módulos vs funcionalidades do plano)
- Evidência: cartão trial diz "Todos os módulos liberados" (`PricingSection.tsx:206`); cada plano diz "14 dias de teste grátis (funcionalidades deste plano)" (linha 510) e leva `?plan=<nome>` (linha 488). No servidor `register_new_tenant` sempre cria o tenant no plano `Plano Prenhez (Trial 14 Dias)` e só guarda `plano_preferido` em `settings` (`20261222150000_pct02_cadastro_e_dados_de_cobranca.sql:152,177-184`). A rota passa o nome do plano, não o id.
- Impacto: expectativa errada (quem clicou no plano básico recebe tudo, ou acha que verá só o básico). Três CTAs "teste grátis" concorrem sem hierarquia.
- Correção: texto único "Teste 14 dias com todos os módulos; depois escolha o plano (você indicou: X)". Usar slug/id estável no `?plan=` e exibir no cadastro "Plano de interesse".
- Aceite: um só texto de trial em todos os pontos; plano escolhido aparece no cadastro e na tela de fim de trial.

### LAN-07 — P1 — Preços: fallbacks inventados e "ilimitado" por sentinela divergente do banco
- Evidência: `useLandingPageData.tsx:~96-101` usa `p.users_limit || 5`, `animals_limit || 1000`, `storage_gb || 20`. O plano enterprise é criado com `animals_limit=0` (`20261213300000...sql:60-62`), que o código da landing converte em "1.000 cabeças". A exibição de "Ilimitados" só vale para 999/99999 (`PricingSection.tsx:409,427`). `farms_limit` (multi-fazenda, anunciado no FAQ) não aparece em nenhum card. Preço mostra só mensal, sem ciclo anual, sem "por mês, cobrança recorrente", sem imposto.
- Impacto: o card pode mostrar limite diferente do aplicado pelo servidor (`fn_pode_modulo`/trigger de limite); risco de cobrança contestada.
- Correção: ler sem `||` (0 = ilimitado, conforme banco); incluir `farms_limit` e a lista de módulos do plano (`modules`); padronizar uma única convenção de ilimitado; mostrar ciclo e, se houver, preço anual.
- Aceite: teste comparando o card com `saas_plans` para cada plano público, incluindo 0 e NULL.

### LAN-08 — P1 — "Plano Prenhez" e outras escolhas de nome/linguagem
- Evidência: o nome do plano de teste `Plano Prenhez` (`PricingSection.tsx:168`) é jargão de reprodução usado como nome de plano; H1 padrão "Tecnologia de Precisão que Transforma sua Produção" (`SystemSettingsContext.tsx:62`) é genérico (serve para qualquer setor); selo "ERP RURAL NATIVO DO CAMPO" (`HeroSection.tsx:409`) é obscuro; "Plano Prenhez" aparece também em `TenantForm.tsx` e no admin.
- Impacto: pecuarista de corte não entende em 5 segundos o que o produto faz e para quem é; "prenhez" confunde com reprodução/leite.
- Correção: H1 específico ("Controle o ganho de peso, o custo por arroba e a margem do seu lote de corte") e sub com o público (pecuária de corte, 200 a 5.000 cabeças). Renomear o cartão para "Teste grátis 14 dias".
- Aceite: teste de 5 segundos com 5 pecuaristas: 4 devem dizer o que o produto faz.

### LAN-09 — P1 — Dados de vitrine fictícios sem rótulo de exemplo
- Evidência: cards do hero (`HeroSection.tsx:486-540`: "4.820 cab.", "GMD 1,42", "R$ 2,4M", "14,8 L/h") e o cadastro (`TenantRegistration.tsx:~310`) são números inventados; o mockup também usa fornecedores reais como exemplo (`InteractiveAppMockup.tsx:265` "BUNGE ALIMENTOS — TED R$ 138.500", "NUTRIEN RURAL — NF 9241"). O texto diz "interface real do sistema" (linha 568) mas é simulação com dados fixos.
- Impacto: marcas de terceiros usadas sem autorização (risco de uso indevido de marca); leitura de "dados reais" quando são ilustrativos.
- Correção: legenda "Dados ilustrativos"; trocar nomes reais por fictícios; trocar "interface real" por "simulação da interface".
- Aceite: toda cifra decorativa com rótulo; nenhuma razão social real nos mocks.

### LAN-10 — P1 — Bullets e promessas a validar contra o produto (Compras, IA, mobile)
- Evidência: Compras: "gera a ordem de compra aprovada automaticamente", "consulta fornecedores cadastrados" (`InteractiveAppMockup.tsx:359`). O código tem cotação em grupo/matriz e pedido, mas não confirma geração automática nem consulta ativa; só a importação de XML é real (`EntryInvoiceForm.tsx:665-674`, via DOMParser, manual, não "automática"). Passo "IA + BI" com ícone de robô (`WorkflowSection.tsx:80-84`) e "alertas de manejo": o Copilot (`components/Copilot/GlobalCopilot.tsx`) não faz chamadas de rede (sem fetch/invoke), indício de regras locais, não IA generativa. "Sem telas desnecessárias... usar no celular ou tablet" (`WorkflowSection.tsx:200-203`) precisa de teste real em celular (a seção abaixo lista o risco de layout).
- Impacto: mesma classe de LAN-01, menor gravidade.
- Correção: reescrever com verbos do que existe ("importa o XML da NF-e de entrada", "compara cotações lado a lado"); trocar "IA" por "alertas e indicadores" salvo prova de modelo; testar fluxos principais em 360 px antes de prometer celular.
- Aceite: tabela "promessa x tela x responsável" preenchida e aprovada.

### LAN-11 — P1 — Funcionalidades reais não divulgadas
- Evidência (rotas em `src/routes/*`, `App.tsx:419-452`): módulo Mercado (cotações, ofertas), Vendas e romaneios de embarque, Aprovações, painel executivo `/painel`, Relatórios, reprodução com protocolos, confinamento, notas de entrada com impostos CBS/IBS (visto em `Purchasing`), exportação completa de dados em ZIP (`TrialExpiredScreen`), adiantamentos, LCDPR (já divulgado), multi-fazenda (só no FAQ). A grade de 7 módulos não inclui Vendas/Mercado; o rodapé lista "Vendas" mas aponta para `/login` (`FooterSection.tsx:109-112`).
- Impacto: subvenda do diferencial real (reprodução, confinamento, custo por @, carência de abate).
- Correção: reorganizar a grade por dor do produtor (ver seção 3) e linkar os módulos do rodapé para âncoras, não para login.
- Aceite: cada módulo de primeiro nível do menu do sistema aparece na landing.

### LAN-12 — P1 — Sem prova social e sem evidência de confiança
- Evidência: depoimentos só aparecem se cadastrados (`FAQSection.tsx:43-46,65`), padrão vazio; não há logos, números de uso, estudo de caso, selos de segurança (MFA, RLS, backup), endereço/CNPJ, nem foto de equipe.
- Impacto: produto novo exige prova; a página não tem nenhuma.
- Correção: 2 ou 3 pilotos com nome, fazenda, cabeças e um número (ex.: "reduziu X dias de fechamento do mês"); selo "dados isolados por fazenda, backup, LGPD"; CNPJ e cidade no rodapé.
- Aceite: ao menos 1 caso real publicado com autorização escrita.

### LAN-13 — P2 — Lead: validação, destino dos dados e retorno ao usuário
- Evidência: `LeadFormSection.tsx:61-72` insere direto em `saas_leads` com a chave anônima; a RLS (`20260619170000...sql:17-19`) é `WITH CHECK (true)`, sem limite de tamanho nem validação de e-mail no banco; cooldown só no `localStorage` (burlável); honeypot "finge sucesso" (linha 40-44). O admin lê pelo painel (`useSaaSAdminLeads.ts`), mas não há notificação por e-mail/WhatsApp ao comercial nem SLA de resposta. Rótulos de Nome, E-mail, Empresa e Mensagem sem `htmlFor` (linhas 216, 243, 302, 329). O consentimento não é gravado com versão/data (só `status: 'Pendente'`). Telefone é opcional, mas o texto promete contato "por telefone ou e-mail" e o público é WhatsApp. Sem origem/UTM/plano de interesse gravados. Sucesso sem prazo ("em breve").
- Impacto: lead pode ser spam em massa, perdido por ninguém ver, ou sem prova de consentimento.
- Correção: RPC `fn_registrar_lead` (valida tamanho, e-mail, rate limit por IP, grava consentimento com versão e carimbo, UTM e referrer) + aviso por e-mail/WhatsApp ao comercial; telefone obrigatório ou "melhor canal"; mensagem de sucesso com prazo ("até 1 dia útil, em horário comercial").
- Aceite: lead gravado com `consent_at` e `terms_version`; comercial notificado em menos de 1 min; 100 envios automáticos seguidos são barrados.

### LAN-14 — P2 — WhatsApp: link quebrado quando o número não está configurado
- Evidência: o botão flutuante some sem número (`FloatingWhatsApp.tsx:10`), mas o CTA final monta `https://wa.me/${settings.landing_whatsapp}` sem checar vazio nem limpar a máscara (`FAQSection.tsx:266-275`); o padrão é `landing_whatsapp: ''` (`SystemSettingsContext.tsx:70`). Mensagem pré-preenchida com texto não codificado ("Olá!%20Tenho...") e os dois botões usam textos diferentes.
- Impacto: botão principal do CTA abre `wa.me/` vazio.
- Correção: componente único `LinkWhatsApp` que limpa dígitos, adiciona 55 se faltar e oculta se vazio.
- Aceite: com número vazio o botão não aparece; com "(62) 91234-5678" abre `wa.me/5562912345678`.

### LAN-15 — P2 — SEO técnico fraco para uma SPA sem pré-renderização
- Evidência: `index.html` é estático e a landing é carregada em `React.lazy`; `description`/`keywords` só são trocados no cliente (`LandingPage.tsx:68-87`); não há `<link rel="canonical">`, `og:url`, `sitemap.xml` (nem linha `Sitemap:` em `robots.txt`), nem `hreflang`; `og:image` e `twitter:image` usam caminho relativo (`/dashboard-v12.png`, `index.html:26,33`), que o WhatsApp, o LinkedIn e o X ignoram ou quebram; o JSON-LD `SoftwareApplication` não tem `offers`, `aggregateRating`, `url`, nem `publisher`; o `FAQPage` JSON-LD é injetado no corpo pelo React (`FAQSection.tsx:63`) e some com o FAQ desligado. `title` e meta iguais em `/termos`, `/privacidade`, `/cadastro`. `meta keywords` irrelevante. Um único H1 correto, mas H2 fora de `<header>/<main>`: a página não tem `<main>`. `public/robots.txt` não bloqueia `/login`, `/relatorios`.
- Impacto: compartilhamento no WhatsApp (canal número 1 do pecuarista) sem imagem; Google indexa pior; páginas legais sem título próprio.
- Correção: URL absoluta no OG, `og:url`, canonical, sitemap (`/`, `/termos`, `/privacidade`, `/cadastro`), pré-renderizar `/` (vite-plugin-prerender ou SSG), `useDocumentTitle` por rota, JSON-LD com `offers` gerado dos planos; criar páginas de conteúdo (ver seção 3).
- Aceite: Rich Results Test e o depurador do Facebook mostram imagem e título; `curl` da home retorna H1 e texto sem JS.

### LAN-16 — P2 — Ícones, manifesto e marca inconsistentes
- Evidência: `index.html:5,19` referencia `/favicon.png`, que não existe em `public/` (só `favicon.svg`); `public/manifest.webmanifest` diz "Elite ERP Agropecuário" com ícone `favicon.ico` inexistente, enquanto `vite.config.ts:49-51` gera "Tauze ERP" (arquivo estático obsoleto); `theme-color` `#27a376` (index.html:14) difere da cor da marca `#00b865`; `geocoding.ts:16` envia User-Agent e e-mail "eliteerp.com". Rodapé escreve o nome em minúsculas (`FooterSection.tsx:101`: `system_name.toLowerCase()`), a barra mostra "SISTEMA DE GESTÃO" e o rodapé "Sistemas de Gestão Rural". `<img alt="Logo">`/"Logo do Sistema" genéricos.
- Impacto: aba do navegador sem ícone, instalação PWA com nome antigo.
- Correção: gerar favicon/PNGs, remover o manifest estático, unificar nome e cor, padronizar slogan e grafia.
- Aceite: console sem 404 de ícone; o Lighthouse PWA instalável com nome "Tauze ERP".

### LAN-17 — P2 — Acessibilidade
- Evidência: botão do FAQ sem `aria-expanded`/`aria-controls` (`FAQSection.tsx:178`); botão de tema só com `title` (`HeroSection.tsx:249`); botão hamburger sem `aria-controls`; links só com ícone no rodapé (Instagram/LinkedIn/YouTube) sem texto acessível (`FooterSection.tsx:133-167`); rótulos de formulário sem `htmlFor` (LAN-13); `CookieConsent` usa `role="dialog"` sem foco inicial; emojis como ícones sem `aria-hidden`; textos de baixo contraste (`--landing-glass-25/30/35` em 10-12 px, ex.: `FooterSection.tsx:103,188`, `FAQSection.tsx:295`); sem `prefers-reduced-motion` (`LandingPage.css` não tem; hero tem 6 animações infinitas); sem `:focus-visible` customizado nos `.btn-*`/`.nav-link`; campos usam `outline: none` inline.
- Impacto: teclado/leitor de tela e WCAG AA (meta razoável para venda a empresas e governo).
- Correção: ajustes acima, `<main>`, skip link, contraste mínimo 4,5:1, `@media (prefers-reduced-motion)`.
- Aceite: axe/Lighthouse acessibilidade ≥ 95, navegação completa por Tab.

### LAN-18 — P2 — Responsividade mobile (a confirmar em aparelho)
- Evidência: layout todo em estilos inline com seletores de atributo frágeis no CSS (`LandingPage.css:319,327-370` casam strings como `repeat(4, 1fr)`; qualquer reformatação do JSX os quebra, e o `WorkflowSection` escreve `repeat(4,1fr)` sem espaço). Grade de 7 módulos em 4 colunas deixa 3 órfãos no desktop (`FeaturesSection.tsx:93`). A partir de 480 px o botão "Teste Gratuito" some da barra (`LandingPage.css:379-382`), restando só "Entrar" e o menu; o hero esconde os cards (`.lp-hero-cards`) e fica sem imagem. Cookie banner e WhatsApp flutuante (60 px, z-index igual 9999) se sobrepõem no canto. Faixa "TESTE TODAS AS FUNCIONALIDADES" com `nowrap` pode estourar em 320 px (`PricingSection.tsx:153`).
- Impacto: o pecuarista acessa por celular; hoje a CTA principal some no mobile.
- Correção: migrar para classes CSS (ou Tailwind) com breakpoints reais; CTA fixa no rodapé do mobile; testar 320/360/390/768.
- Aceite: capturas em 360 px sem rolagem horizontal; CTA visível em toda tela.

### LAN-19 — P2 — Performance
- Evidência: toda a landing é um chunk lazy (bom), mas arrasta `framer-motion` (lead e WhatsApp), supabase client, e 775 linhas do simulador; o `og:image` pesa 288 KB (`dashboard-v12.png`); `public/1-4.png/.webp` somam ~1,0 MB (PNG 936 KB) e não são referenciados por nenhum arquivo em `src` (sem `grep` hits); `<img>` do mockup não tem `width/height` (CLS) nem `srcset`; fontes Inter declaradas inline (`LandingPage.tsx:153`), sem preload visível; 3 chamadas de rede antes de pintar planos (planos, campanha, cotações CEPEA, 2 câmbios sequenciais a cada 15 min). Planos aparecem só após carregamento ("Carregando ofertas comerciais...", `PricingSection.tsx:105-108`), sem esqueleto.
- Correção: remover assets mortos, servir WebP/AVIF com dimensões, câmbio em paralelo (`Promise.all`) ou via cache próprio, cache de planos no build (SSG) com revalidação.
- Aceite: LCP < 2,5 s e CLS < 0,1 em 4G simulado.

### LAN-20 — P2 — Estrutura de conversão e CTAs
- Evidência: 9 CTAs "teste" com 5 textos diferentes ("Teste Gratuito", "COMEÇAR TESTE COMPLETO", "TESTE GRATUITO" em cada plano, `landing_hero_cta`, "Solicitar demonstração gratuita") mais dois "Acessar o ERP" para quem já é cliente competindo com o CTA no hero (`HeroSection.tsx:447-449`) e no final. Duas ofertas finais concorrem (lead form e CTA WhatsApp) e dizem coisas diferentes ("Demo gratuita de 30 min com dados reais" versus formulário). Selos "Sem fidelidade / Suporte em PT-BR" sem contrato/termo que os sustente (`TermosDeUso` não menciona fidelidade). "Sem cartão" aparece no trial (`PricingSection.tsx:232`) e no CTA, o que é coerente com o cadastro (sem campo de cartão).
- Correção: um CTA primário ("Começar teste grátis de 14 dias"), um secundário ("Falar no WhatsApp"); "Entrar" só na navbar.
- Aceite: no máximo 2 textos de CTA na página inteira.

### LAN-21 — P2 — FAQ curto e com lacunas de objeção
- Evidência: 5 perguntas (`FAQSection.tsx:15-36`). Faltam: preço e reajuste, "e se eu cancelar?", onde ficam meus dados/segurança/backup, importação de planilha (modelo disponível?), quantos usuários, integração com contador/SISBOV/GTA/Sisbov, certificado, treinamento, suporte (horário), diferença para planilha. A resposta de implantação (linha 29-31) é vaga. O JSON-LD usa o mesmo texto, então melhorar o FAQ melhora o SEO.
- Correção: 12 a 15 perguntas agrupadas, com respostas de 2 linhas e link para a ajuda (`public/ajuda/*.md` existe e não é linkado na landing).
- Aceite: FAQ cobre preço, cancelamento, dados, importação, suporte, GTA/fiscal, offline.

### LAN-22 — P2 — Cadastro (`/cadastro`) após o clique
- Evidência: `TenantRegistration.tsx:183-300`: valida termos, WhatsApp, UF e política de senha; mensagens de erro mapeadas; confirmação por e-mail; Google OAuth presente (linha ~715). Pontos fracos: rótulos sem `htmlFor`; a página mostra de novo KPIs inventados (linhas 305-320); mensagem "senha deve conter pelo menos 6 caracteres" (linha 239) contradiz a política própria; o aviso do plano só aparece se `?plan` existe e não se verifica o nome no servidor (o servidor ignora o plano inexistente, bom); sem reenvio do link de confirmação; sem CNPJ/cidade (a RPC aceita `p_document`, `p_cidade`, mas o formulário não envia); `window.location.href='/painel'` em vez de `navigate`. Não se registra a origem (UTM) da conta.
- Correção: reenvio de e-mail, UTM e plano de interesse gravados, remover números fictícios.
- Aceite: conta criada traz origem/plan; reenvio funciona.

### LAN-23 — P3 — Textos e consistência
- `HeroSection.tsx:409` "ERP RURAL NATIVO DO CAMPO" (sentido pouco claro). `FAQSection.tsx:249` "Pronto para transformar a gestão" repete a frase de `LeadFormSection.tsx:131` "Pronto para impulsionar seus resultados?". Dois blocos "Fale conosco" seguidos. "Plano Prenhez" repetido. Mistura de CAIXA ALTA agressiva ("COMEÇAR TESTE COMPLETO") e frases normais. Emojis como ícones (🐄🚜) em vez de SVG, o que renderiza diferente entre sistemas. Nenhuma versão em espanhol/inglês (mercado Paraguai/Bolívia/Uruguai) e sem seletor de idioma: aceitável por ora, mas registrar. Mensagem de sucesso do lead fala de "consultoria agrícola" (`LeadFormSection.tsx:185`), que a empresa pode não oferecer.
- Aceite: revisão ortográfica e de tom única, glossário de marca (Tauze ERP, "teste grátis", "fazenda").

### LAN-24 — P3 — Ticker de cotações
- Evidência: bom no princípio (sem dado, some). Rótulo "BOI GORDO CEPEA" sem região/base (SP) e "/@" sem lembrar que arroba de boi é 15 kg de carcaça; "BEZERRO MS" como "/cab" sem indicar peso/categoria. Dependência direta de AwesomeAPI (CORS, limite, fora do SLA). Sem aria-live/pausa em movimento contínuo (acessibilidade WCAG 2.2.2).
- Correção: tooltip com fonte/praça/data, botão pausar, câmbio via cache próprio.
- Aceite: cada cotação mostra fonte, praça e data.

### LAN-25 — P3 — Tema
- Evidência: padrão escuro (`LandingPage.tsx:56-62`); o público rural em tela externa ao sol costuma preferir claro; o modo é salvo em `localStorage` sem consultar `prefers-color-scheme`. `Legal*` sempre claro com cores fixas, sem relação com a landing.
- Correção: respeitar o sistema e testar contraste nos dois.

## 3. Proposta de nova estrutura da página (foco em conversão)

1. Barra de aviso opcional (campanha/Black Friday do pecuarista), cotações CEPEA em linha fina (não como primeiro elemento).
2. Navegação enxuta: Solução, Para quem, Planos, Perguntas, Entrar; CTA único "Teste grátis 14 dias". CTA fixa no mobile.
3. Hero: H1 em linguagem do curral ("Saiba quanto custa cada arroba que você produz"), sub com público (pecuária de corte, 200 a 5.000 cabeças), CTA primário + secundário WhatsApp; capturas reais do produto (painel e pesagem em lote) no lugar de números inventados; 3 selos verificáveis (14 dias sem cartão, funciona sem sinal no curral, dados exportáveis).
4. Faixa de prova: 3 a 5 números reais de uso e 1 depoimento com foto/nome/fazenda.
5. "Do curral ao caixa" em 3 dores: (a) Peso e ganho (pesagem em lote offline, GMD, previsão de abate, lotes), (b) Custo e margem (custo por @, nutrição/confinamento, compras e estoque, financeiro com conciliação OFX e DRE), (c) Sanidade e reprodução (carência de abate, protocolos, IATF, alertas) mais fiscal (LCDPR, NF-e de entrada). Cada bloco com uma captura real e um resultado concreto.
6. Demo real: vídeo curto de 90 s (ou tour guiado com dados fictícios rotulados), substituindo o simulador de 775 linhas.
7. Para o gerente e o dono: multi-fazenda, permissões por cargo, auditoria, MFA, painel executivo.
8. Comparativo "planilha x Tauze" e migração: importa seu rebanho de planilha no mesmo dia.
9. Planos: tabela com ciclo mensal/anual, limites (usuários, cabeças, fazendas, GB), módulos, FAQ de preço; destaque no recomendado; trial descrito uma só vez.
10. Segurança e LGPD: onde ficam os dados, backup, isolamento por fazenda, exportação, subprocessadores.
11. FAQ ampliado (12-15 itens) com link para a ajuda.
12. CTA final único (teste grátis) + WhatsApp; formulário de contato só para planos grandes/rede de fazendas ("Falar com especialista").
13. Rodapé completo: razão social, CNPJ, cidade, e-mail do encarregado, Termos, Privacidade, cookies, redes, status do sistema.
Páginas extras de SEO: `/pecuaria-de-corte`, `/custo-por-arroba`, `/lcdpr`, `/controle-de-gmd`, `/software-confinamento`, `/precos`, blog com cotação semanal.

## 4. Ideias

- Calculadora de margem por @ na própria landing (preço de venda, GMD, custo diário), capturando e-mail ao final ("receba o relatório"); é o melhor isca para pecuarista.
- Baixar modelo de planilha de importação do rebanho antes mesmo do cadastro.
- Onboarding do trial com dados de exemplo ("Fazenda Modelo") e checklist de 5 passos (primeiro lote, primeira pesagem, primeiro custo).
- Programa de indicação (um mês grátis para quem indica uma fazenda) e parcerias com cooperativas/consultores/agrônomos.
- Selo "Cotações CEPEA em tempo quase real" com widget embutível em sites parceiros (aquisição orgânica).
- WhatsApp com mensagem pré-preenchida por seção ("Quero ver o módulo de confinamento").
- Eventos de funil já existem (`landingTrack.ts`): criar painel (visita > CTA > cadastro > e-mail confirmado > 1ª pesagem) e testar A/B no H1 e na CTA.
- Versão em espanhol para Paraguai/Bolívia/Uruguai depois que o produto tiver prova local.
- Página de status/changelog pública para reforçar confiança e reduzir tickets.

## 5. Ordem sugerida de execução (para a implementação)

1. Imediato (meio dia): LAN-01, LAN-02, LAN-05, LAN-14, LAN-16 (cópia + toggle + âncoras + links + ícones).
2. Curto (2 a 3 dias): LAN-04 (consentimento), LAN-06/07 (planos e trial), LAN-13 (lead via RPC e notificação), LAN-15 (OG absoluto, sitemap, canonical).
3. Com o jurídico (paralelo): LAN-03.
4. Redesenho de conteúdo (1 a 2 semanas): LAN-08, 09, 10, 11, 12, 20, 21, 23, seção 3, depois LAN-17/18/19 junto com a migração de estilos inline para CSS.
