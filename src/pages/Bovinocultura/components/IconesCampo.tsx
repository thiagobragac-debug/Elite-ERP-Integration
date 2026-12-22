import React from 'react';

/** Desenhos de fazenda que a biblioteca de ícones não tem, no mesmo traço dos demais (24x24, linha 2). */
type Props = { size?: number };

const Icone: React.FC<Props & { children: React.ReactNode }> = ({ size = 24, children }) => (
  <svg
    width={size}
    height={size}
    viewBox="0 0 24 24"
    fill="none"
    stroke="currentColor"
    strokeWidth={1.8}
    strokeLinecap="round"
    strokeLinejoin="round"
    aria-hidden="true"
  >
    {children}
  </svg>
);

/** Cabeça de bovino: chifres, orelhas, cara e focinho. */
const Cabeca = () => (
  <>
    <path d="M7.5 7C5.5 6.5 4.5 5 4.5 3" />
    <path d="M16.5 7c2-.5 3-2 3-4" />
    <path d="M7 9.5C4.8 9 3 9.6 2 11c1.3 1.6 3.2 2 5 1.3" />
    <path d="M17 9.5c2.2-.5 4 .1 5 1.5-1.3 1.6-3.2 2-5 1.3" />
    <path d="M7 12.3V10a5 4.5 0 0 1 10 0v2.3l-1.3 3.4" />
    <path d="m7 12.3 1.3 3.4" />
    <rect x="7.5" y="15" width="9" height="6.5" rx="3.25" />
    <path d="M10.3 18.3h.01M13.7 18.3h.01" />
  </>
);

/** Nasceu: bezerro (sem chifres, orelhas grandes, topete). */
export const IconeBezerro: React.FC<Props> = (p) => (
  <Icone {...p}>
    <path d="M10.5 5.8c0-1.6 1-2.8 2.5-3.3-.3 1.2 0 2 .8 2.6" />
    <path d="M7.2 9C5 7.6 2.8 7.8 1.8 9.2c1 2.2 3.2 3.2 5.4 2.6" />
    <path d="M16.8 9c2.2-1.4 4.4-1.2 5.4.2-1 2.2-3.2 3.2-5.4 2.6" />
    <path d="M7 12.5V10.8a5 5 0 0 1 10 0v1.7l-1.3 3.2" />
    <path d="m7 12.5 1.3 3.2" />
    <rect x="7.5" y="15" width="9" height="6.5" rx="3.25" />
    <path d="M10 11.5h.01M14 11.5h.01M10.3 18.3h.01M13.7 18.3h.01" />
  </Icone>
);

/** Morreu: cabeça de bovino com os olhos em X. */
export const IconeObito: React.FC<Props> = (p) => (
  <Icone {...p}>
    <Cabeca />
    <path d="m9 9.5 2 2m0-2-2 2M13 9.5l2 2m0-2-2 2" />
  </Icone>
);

/** Cocho: o boi comendo na calha. */
export const IconeCocho: React.FC<Props> = (p) => (
  <Icone {...p}>
    <path d="M9 4C7.5 3.5 7 2.5 7 1.5M15 4c1.5-.5 2-1.5 2-2.5" />
    <path d="M9 6C7 5.3 5.2 5.8 4.5 7c1.3 1.4 3 1.7 4.6 1M15 6c2-.7 3.8-.2 4.5 1-1.3 1.4-3 1.7-4.6 1" />
    <path d="M9 9V6a3 3 0 0 1 6 0v3l-.8 3a2.2 2.2 0 0 1-4.4 0L9 9Z" />
    <path d="M2 15h20l-2 4.5H4L2 15Z" />
    <path d="M5.5 19.5 4.5 22.5M18.5 19.5l1 3" />
    <path d="M5 15c.800-1.5 2-2 3.5-1.8M19 15c-.800-1.5-2-2-3.5-1.8" />
  </Icone>
);

/** Pesar: o boi em cima da plataforma da balança. */
export const IconeBalancaGado: React.FC<Props> = (p) => (
  <Icone {...p}>
    <path d="M6 6.5h9l1.5-2.5h3l2 3-1.5 2H18l-1 3.5v3h-2v-3H9v3H7v-3L5.5 10 3 12.5" />
    <path d="M6 6.5 5.5 10M19 4l.5-1.8" />
    <rect x="2.5" y="17.5" width="19" height="3.5" rx="1" />
    <path d="M10 19.25h4" />
  </Icone>
);

/** Mover de pasto: de um capim para o outro. */
export const IconeMoverPasto: React.FC<Props> = (p) => (
  <Icone {...p}>
    <path d="M5 11c2-6 12-6 14 0" />
    <path d="m15.5 9.5 3.5 1.5 1-3.7" />
    <path d="M2 21h8M14 21h8" />
    <path d="M6 21v-6M6 21c0-3-1.5-4.5-3.5-5M6 21c0-3 1.5-4.5 3.5-5" />
    <path d="M18 21v-6M18 21c0-3-1.5-4.5-3.5-5M18 21c0-3 1.5-4.5 3.5-5" />
  </Icone>
);

/** Apartar: a porteira do curral. */
export const IconePorteira: React.FC<Props> = (p) => (
  <Icone {...p}>
    <path d="M3 3.5v17M21 3.5v17" />
    <path d="M3 7h18M3 12h18M3 17h18" />
    <path d="m3 17 18-10" />
  </Icone>
);
