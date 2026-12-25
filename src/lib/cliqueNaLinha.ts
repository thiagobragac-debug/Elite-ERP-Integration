import type { MouseEvent } from 'react';

/**
 * Clicar na linha abre o registro. A linha aciona um botão que ela mesma já mostra, então o clique
 * nunca faz nada que o usuário não possa fazer pelos botões (perfil sem "Editar" não edita).
 * Ordem: consultar (dossiê, detalhes), depois editar, por último histórico.
 * Linha só com ações que gravam algo (aprovar, excluir, dar baixa) não responde ao clique.
 */
const ORDEM = [
  /^(dossiê|detalhes|ver (?!auditoria)|visualizar|extrato|comparativo)/i,
  /^(editar|configurar)/i,
  /^(histórico|logs|ver auditoria|execução|eventos)/i,
];

const INTERATIVO =
  'button, a, input, select, textarea, label, summary, [role="button"], [contenteditable="true"]';

const nomeDoBotao = (b: Element) =>
  (b.getAttribute('title') || b.getAttribute('aria-label') || b.textContent || '').trim();

export function botaoQueAbre(linha: Element): HTMLElement | null {
  const botoes = Array.from(linha.querySelectorAll<HTMLElement>('button, a[href]')).filter(
    (b) => !(b as HTMLButtonElement).disabled
  );
  for (const padrao of ORDEM) {
    const achado = botoes.find((b) => padrao.test(nomeDoBotao(b)));
    if (achado) {
      return achado;
    }
  }
  return null;
}

/** Linha do corpo onde o mouse está, ou null se ele está sobre um botão, link ou campo. */
function linhaDoEvento(e: MouseEvent<HTMLTableElement>): HTMLTableRowElement | null {
  const alvo = e.target as Element;
  // janela aberta de dentro da linha: o clique nela sobe pelo React, mas não é clique na tabela
  if (!e.currentTarget.contains(alvo)) {
    return null;
  }
  const linha = alvo.closest('tr');
  if (!linha || !linha.closest('tbody') || linha.closest('table') !== e.currentTarget) {
    return null;
  }
  const interativo = alvo.closest(INTERATIVO);
  return interativo && linha.contains(interativo) ? null : linha;
}

/** Espalhar em `<table>`: `<table className="tabela-quadro" {...cliqueNaLinha}>`. O `ModernTable` já usa. */
export const cliqueNaLinha = {
  onClick: (e: MouseEvent<HTMLTableElement>) => {
    const linha = linhaDoEvento(e);
    // quem arrasta para copiar um texto da linha não quer abrir o registro
    if (!linha || window.getSelection()?.toString()) {
      return;
    }
    botaoQueAbre(linha)?.click();
  },
  /** A mãozinha só aparece na linha que abre algo. */
  onMouseOver: (e: MouseEvent<HTMLTableElement>) => {
    const linha = linhaDoEvento(e);
    linha?.toggleAttribute('data-abre', !!botaoQueAbre(linha));
  },
};
