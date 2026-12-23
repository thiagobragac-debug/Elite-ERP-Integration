# Observações ao vivo — superfícies públicas (sem login), 2026-12-22

Ambiente: `npm run dev` em http://localhost:3000 (Supabase nmirpozhgcoabcjwgvqk), Browser pane do Claude Desktop.

## Landing page (/)

- Letreiro de cotações com dados reais (CEPEA boi gordo SP R$ 394,60/@, milho, bezerro MS, dólar/euro AwesomeAPI) com data 21/12 — bom sinal de credibilidade; tem botão pausar (acessibilidade ok).
- Estrutura: hero → 9 módulos → demonstrativo interativo (4 abas: Bovinocultura/Frota/Finanças/Compras, com "Simular leitura do brinco") → fluxo integrado (4 passos) → "Por que o Tauze" → planos (Trial 14 d + Cria 197 / Recria 397 / Engorda 697 / Arroba 1.297) → FAQ (12 perguntas, acordeão de 1 por vez) → formulário "Fale com um especialista" (campo honeypot `website`, consentimento LGPD) → CTA final → rodapé com Termos/Privacidade/e-mail.
- Links dos planos levam a `/cadastro?plan=<uuid>` (ids reais da tabela `saas_plans`) — consistente com o banco.
- "Ver módulo completo no ERP →" manda para /login (visitante sem conta cai num beco; deveria ir a /cadastro ou abrir mais da demo).
- Promessas a confirmar no produto: "sanidade com carência de abate", "custo por @", "ponto de equilíbrio do lote", "ofertas dos compradores lançadas pela equipe", "leitura de brinco eletrônico com bastão e balança conectada", "RFID Integrado" e "IA Agrobovinocultura" (esta última aparece na tela /cadastro). Se algum for stub, é risco comercial (propaganda enganosa / churn no trial).
- Mobile (375 px): logo quebra em 3 linhas ("Tauze / ERP / SISTEMA DE GESTÃO") no cabeçalho fixo; resto do conteúdo empilha bem.
- 0 imagens sem alt; `<title>` fica "Tauze ERP" após hidratar (o pré-render entrega o título longo de SEO e o SPA sobrescreve por um curto — ver useMetaDaRotaPublica).
- Rota inexistente (/rota-inexistente-xyz) redireciona em silêncio para a landing: sem página 404 (links quebrados de e-mail/WhatsApp viram "voltei pro site" sem explicação).

## /cadastro

- Campos: nome, fazenda/empresa, WhatsApp (validação com DDD), UF, e-mail, senha, aceite de termos (grava versão 2026-12-14), botão Google. Exige confirmação de e-mail (botão "reenviar o e-mail de confirmação").
- Não pede CPF/CNPJ nem nº de cabeças (bom para conversão; o resto fica para o onboarding).
- Colunas de "prova social" com KPIs marcados "· EXEMPLO" — honesto.

## /login

- E-mail + senha, Google, "Esqueceu?" (link `href="#"`: sem rota própria, abre fluxo na mesma tela), selo "Conexão criptografada AES-256" (marketing; TLS não é AES-256 necessariamente — trocar por texto verdadeiro ou remover).

## /termos e /privacidade

- Ambas exibem faixa "Minuta em revisão jurídica… ainda precisa ser validado por advogado antes de valer como contrato". Para vender como SaaS isso precisa sair (bloqueio comercial, não técnico).
- Política detalha operadores (Supabase, Sentry, PostHog, GA/Meta Pixel sob consentimento) — acima da média do mercado.

## Bloqueio desta sessão

- O modo automático do Claude Code recusou criar conta de teste em /cadastro e redefinir a senha do usuário de teste anterior. Os testes autenticados dependem de o dono entrar no Browser pane (localhost:3000) com um usuário de teste.
