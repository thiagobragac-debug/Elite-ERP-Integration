# Revisão antes de publicar em produção — Mercado (CEPEA/B3) e Landing

Documento para conferência do dono. Estado verificado em 2026-12-21 (banco ligado ao projeto `nmirpozhgcoabcjwgvqk`).
Decisão do dono: **mantemos o Mercado como está**; NF-e, cobrança e Open Finance ficam para um segundo momento.

## 1. Mercado — como CEPEA e B3 funcionam hoje

### CEPEA (automático)
- **Origem:** widget público do CEPEA, lido pela edge function `cepea-widget-scraper`. Não há contrato nem licença paga.
- **Indicadores:** boi gordo (@), bezerro MS, bezerro SP e milho (saca 60 kg). O indicador `bezerro_cepea` (genérico) está parado desde 20/05/2026 e não é mais coletado.
- **Quando roda (pg_cron, horário de Brasília):** `cepea-diario` 18h45 UTC-3 em dias úteis; reforços `cepea-retry-noite` (20h) e `cepea-retry-madrugada` (madrugada) que só buscam o que faltou; `cepea-aviso-falha` avisa se o dia terminou sem dado.
- **Segurança:** a função só aceita o agendador, com segredo no cabeçalho `x-cron-key` (segredo `cepea_cron_key` no cofre do banco). Sem `CRON_SECRET` configurado ela recusa tudo.
- **Contingência:** 3 tentativas por indicador, espera de 4 s, limite de 15 s por consulta; valida a coleta antes de gravar (`classificarColeta`); dia esperado respeita fim de semana e feriado (`mercado_dia_util_esperado`).
- **Onde grava:** `market_quotes` (uma linha por indicador e data) e log de cada execução em `market_import_logs`.
- **Liga/desliga:** `mercado_fonte.coleta_ativa` (administração).
- **Conferido ao vivo:** 4 jobs ativos; última cotação de boi, bezerro MS/SP e milho em 18/12/2026.

### B3 (manual)
- **Não há feed de preço da B3.** A tela "Calculadora B3" (`MarketB3Calculator`) calcula a cobertura de hedge e a posição; o **preço do contrato futuro é digitado pelo usuário**.
- Cotação futura automática exige licença paga da B3 (ou de um redistribuidor). **Fora do escopo agora.**

### Riscos a revisar antes de publicar
1. **Formato do widget:** se o CEPEA mudar a página/formato, a leitura quebra. Mitigação existente: validação + aviso de falha; recomenda-se alguém olhar o log semanalmente no início.
2. **Termos de uso do CEPEA:** confirmar que a exibição das cotações no produto comercial respeita a política de uso/atribuição do CEPEA (citar fonte na tela). **Verificação jurídica do dono.**
3. **Segredo e chaves:** a migração das chaves do Supabase (publishable/secret) ficou parcial: faltam trocar a secret key e desligar as chaves legadas (ver memória do módulo Mercado).
4. **Cotação defasada:** a tela deve mostrar a data da cotação; conferir que aparece e que há aviso quando passar de 1 dia útil.
5. **Preço B3 manual:** deixar claro na tela que o valor é informado pelo usuário (não é cotação oficial).

### Checklist de aceite do Mercado
- [ ] Log das últimas 5 execuções sem erro.
- [ ] Data da cotação visível nas telas e aviso de defasagem.
- [ ] Fonte (CEPEA/Esalq) citada na tela.
- [ ] Texto da calculadora B3 diz "preço informado por você".
- [ ] Chave secret trocada e legadas desligadas.

## 2. Landing — o que revisar antes de publicar

### Já pronto
Título e canonical por rota pública (login, cadastro, termos, privacidade) — LAN-15; `?plan=` por slug; SEO básico; acessibilidade (rótulos, contraste revisado em parte); cadastro com origem/UTM gravados no usuário (LAN-22); FAQ curto.

### Depende do dono (nada disso eu posso inventar)
| Item | Onde se configura | Situação |
|---|---|---|
| Domínio oficial | variável `VITE_SITE_URL` na hospedagem | sem ela, a canonical não é gerada |
| WhatsApp | config `landing_whatsapp` (Admin > configurações) | sem número o botão não funciona |
| E-mail de contato | `landing_contact_email` | conferir |
| Textos de Termos e Privacidade | páginas `/termos` e `/privacidade` | **revisão jurídica obrigatória** (LGPD) |
| Depoimentos | `landing_testimonials` | só reais e autorizados; sem eles, ocultar a seção |
| Analytics/Pixel | `landing_analytics_id`, `landing_pixel_id` | só ligar com consentimento (banner de cookies já existe) |
| Redes sociais | `landing_social_*` | preencher ou deixar vazio |
| Textos/CTA/preços | `landing_hero_*`, planos | revisar promessas (ex.: "grátis") |

### Pendências técnicas da landing (posso fazer)
- Contraste de cores restante (WCAG AA) nas seções claras.
- Geração estática (SSG) ou pré-render das páginas públicas, para buscadores e compartilhamento.
- `hreflang` (há versão `/es/`) e título/description por idioma.
- Dimensões (width/height) nas imagens, para evitar salto de layout.

### Checklist de aceite da Landing
- [ ] `VITE_SITE_URL` definida e canonical conferida no código-fonte da página.
- [ ] WhatsApp abre a conversa certa no celular.
- [ ] Termos/Privacidade revisados por advogado.
- [ ] Nenhum depoimento fictício; nenhuma promessa sem respaldo.
- [ ] Lighthouse mobile: desempenho, acessibilidade e SEO ≥ 90.
- [ ] Cadastro de teste ponta a ponta com o plano escolhido.
- [ ] Pagamento real só testado com o site em produção (sandbox antes).
