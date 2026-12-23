import React from 'react';

/** Ícones de traço da landing (24x24). Substituem os emojis dos cartões. */
const TRACOS: Record<string, React.ReactNode> = {
  painel: (
    <>
      <rect x="3" y="3" width="7" height="9" rx="1.5" />
      <rect x="14" y="3" width="7" height="5" rx="1.5" />
      <rect x="14" y="12" width="7" height="9" rx="1.5" />
      <rect x="3" y="16" width="7" height="5" rx="1.5" />
    </>
  ),
  boi: (
    <>
      <path d="M4 5c0 3 2 4 4 4M20 5c0 3-2 4-4 4" />
      <path d="M8 9h8l1.5 5-2.5 6h-6l-2.5-6z" />
      <path d="M10.5 17h3M10 12.5h.01M14 12.5h.01" />
    </>
  ),
  trator: (
    <>
      <circle cx="7" cy="17" r="3" />
      <circle cx="18" cy="17.5" r="2" />
      <path d="M10 17h6M4 14V7h7l3 5h5v3.5" />
    </>
  ),
  caixa: (
    <>
      <path d="M3 8l9-5 9 5v8l-9 5-9-5z" />
      <path d="M3 8l9 5 9-5M12 13v8" />
    </>
  ),
  financeiro: <path d="M3 20h18M6 20V11M12 20V4M18 20v-6" />,
  caminhao: (
    <>
      <path d="M2 16V7h11v9M13 10h5l4 4v2h-9" />
      <circle cx="6.5" cy="18" r="2" />
      <circle cx="17.5" cy="18" r="2" />
    </>
  ),
  mercado: (
    <>
      <path d="M3 17l6-6 4 4 8-8" />
      <path d="M15 7h6v6" />
    </>
  ),
  escudo: (
    <>
      <path d="M12 3l8 3v6c0 5-3.5 8-8 9-4.5-1-8-4-8-9V6z" />
      <path d="M8.5 12l2.5 2.5 4.5-5" />
    </>
  ),
  relatorio: (
    <>
      <circle cx="12" cy="12" r="9" />
      <path d="M12 3v9l6.5 6" />
    </>
  ),
  documento: (
    <>
      <path d="M6 3h9l4 4v14H6z" />
      <path d="M14 3v5h5M9 13h7M9 17h7" />
    </>
  ),
  celular: (
    <>
      <rect x="7" y="2.5" width="10" height="19" rx="2.5" />
      <path d="M11 18.5h2" />
    </>
  ),
  planilha: (
    <>
      <rect x="3" y="4" width="18" height="16" rx="2" />
      <path d="M3 10h18M3 15h18M9 4v16" />
    </>
  ),
  cadeado: (
    <>
      <rect x="5" y="11" width="14" height="10" rx="2" />
      <path d="M8 11V7a4 4 0 0 1 8 0v4" />
    </>
  ),
  suporte: (
    <>
      <path d="M4 13a8 8 0 0 1 16 0" />
      <rect x="3" y="13" width="4" height="6" rx="1.5" />
      <rect x="17" y="13" width="4" height="6" rx="1.5" />
      <path d="M20 19c0 2-2 3-5 3" />
    </>
  ),
  usuarios: (
    <>
      <circle cx="9" cy="8" r="3.5" />
      <path d="M2.5 20c0-3.6 2.9-6 6.5-6s6.5 2.4 6.5 6M16 4.8a3.5 3.5 0 0 1 0 6.4M18.5 14.6c1.9.9 3 2.7 3 5.4" />
    </>
  ),
  casa: (
    <>
      <path d="M3 11l9-7 9 7" />
      <path d="M5 10v10h14V10M10 20v-6h4v6" />
    </>
  ),
  disco: (
    <>
      <ellipse cx="12" cy="6" rx="8" ry="3" />
      <path d="M4 6v12c0 1.7 3.6 3 8 3s8-1.3 8-3V6M4 12c0 1.7 3.6 3 8 3s8-1.3 8-3" />
    </>
  ),
  etiqueta: (
    <>
      <path d="M3 12V4h8l10 10-8 8z" />
      <path d="M7.5 8.5h.01" />
    </>
  ),
  estrela: (
    <path d="M12 3l2.7 5.6 6.1.8-4.5 4.3 1.1 6.1L12 16.9 6.6 19.8l1.1-6.1L3.2 9.4l6.1-.8z" />
  ),
  certo: <path d="M4 12.5l5 5L20 6.5" />,
  errado: <path d="M6 6l12 12M18 6L6 18" />,
  seta: <path d="M5 12h14M13 6l6 6-6 6" />,
  sol: (
    <>
      <circle cx="12" cy="12" r="4.5" />
      <path d="M12 2v2.5M12 19.5V22M2 12h2.5M19.5 12H22M4.9 4.9l1.8 1.8M17.3 17.3l1.8 1.8M4.9 19.1l1.8-1.8M17.3 6.7l1.8-1.8" />
    </>
  ),
  lua: <path d="M21 12.8A9 9 0 1 1 11.2 3 7 7 0 0 0 21 12.8z" />,
  menu: <path d="M4 7h16M4 12h16M4 17h16" />,
  sinal: (
    <>
      <path d="M2 2l20 20M8.5 16.5a5 5 0 0 1 7 0M5 13a10 10 0 0 1 5.2-2.7M19 13a10 10 0 0 0-3-2" />
      <path d="M12 20h.01" />
    </>
  ),
};

export type NomeIcone = keyof typeof TRACOS;

export const Icone: React.FC<{ nome: string; tamanho?: number; espessura?: number }> = ({
  nome,
  tamanho = 22,
  espessura = 1.8,
}) => (
  <svg
    width={tamanho}
    height={tamanho}
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    strokeWidth={espessura}
    strokeLinecap="round"
    strokeLinejoin="round"
    aria-hidden="true"
    style={{ flexShrink: 0 }}
  >
    {TRACOS[nome] ?? TRACOS.painel}
  </svg>
);

/** Escolhe o ícone pelo título do módulo; devolve null quando o título é desconhecido (módulo do admin). */
export const iconeDoModulo = (titulo: string): string | null => {
  const t = titulo.toLowerCase();
  const regras: [RegExp, string][] = [
    [/bovin|rebanho|gmd|pecu/, 'boi'],
    [/frota|diesel|m[aá]quina/, 'trator'],
    [/compra|estoque/, 'caixa'],
    [/financ|fluxo|caixa/, 'financeiro'],
    [/venda|embarque/, 'caminhao'],
    [/mercado|pre[cç]o/, 'mercado'],
    [/seguran|auditoria/, 'escudo'],
    [/\bbi\b|relat[oó]rio/, 'relatorio'],
    [/lcdpr|fisc/, 'documento'],
  ];
  return regras.find(([re]) => re.test(t))?.[1] ?? null;
};
