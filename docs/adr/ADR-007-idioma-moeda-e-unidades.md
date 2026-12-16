# ADR-007 — Idioma, moeda e unidades (UX-12)

- **Status:** aceita (2026-12-15)
- **Contexto:** o produto é só em português do Brasil, em real e com unidades brasileiras (arroba de 15 kg de
  carcaça, hectare, UA de 450 kg). Não há biblioteca de tradução no `package.json` e os textos são fixos nas telas.
- **Decisão:** **não traduzir agora.** O mercado-alvo é gado de corte no Brasil, onde pt-BR/BRL/@ é o correto.
  Internacionalizar só complicaria o código sem cliente que peça.
- **Gatilho para reabrir:** primeiro contrato real no Paraguai, Bolívia ou Uruguai.
- **Como seria (se reaberta):** adotar `react-i18next`; extrair textos por módulo (começando por Login, menu e
  Financeiro); guardar moeda e peso da arroba por organização (`tenants.settings`), em vez de constantes; manter as
  convenções zootécnicas (rendimento 52%, UA 450 kg) como padrão e permitir sobrescrever por organização.
- **Consequências:** textos novos continuam em português; evitar montar frases por concatenação que dificultem a
  extração futura; não espalhar `R$` e `15` (kg da arroba) em código novo, usar os utilitários existentes.
