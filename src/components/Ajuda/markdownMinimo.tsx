import React from 'react';

// Renderizador mínimo de Markdown (títulos #/##, listas "-" e "1.", **negrito**, `código`, parágrafos).
// Devolve elementos React (nunca HTML cru), então o texto do artigo não executa nada.

function inline(texto: string, chave: string): React.ReactNode[] {
  const partes = texto.split(/(\*\*[^*]+\*\*|`[^`]+`)/g).filter(Boolean);
  return partes.map((p, i) => {
    if (p.startsWith('**') && p.endsWith('**')) {
      return <strong key={`${chave}-${i}`}>{p.slice(2, -2)}</strong>;
    }
    if (p.startsWith('`') && p.endsWith('`')) {
      return <code key={`${chave}-${i}`}>{p.slice(1, -1)}</code>;
    }
    return <React.Fragment key={`${chave}-${i}`}>{p}</React.Fragment>;
  });
}

export function renderMarkdownMinimo(md: string): React.ReactNode[] {
  const linhas = md.replace(/\r\n/g, '\n').split('\n');
  const out: React.ReactNode[] = [];
  let lista: { ordenada: boolean; itens: string[] } | null = null;
  const fechaLista = () => {
    if (!lista) {
      return;
    }
    const Tag = lista.ordenada ? 'ol' : 'ul';
    out.push(
      <Tag key={`l${out.length}`} style={{ paddingLeft: 20, margin: '8px 0' }}>
        {lista.itens.map((t, i) => (
          <li key={i}>{inline(t, `li${out.length}-${i}`)}</li>
        ))}
      </Tag>
    );
    lista = null;
  };
  linhas.forEach((l, idx) => {
    const t = l.trim();
    const h = /^(#{1,3})\s+(.*)$/.exec(t);
    const ul = /^[-*]\s+(.*)$/.exec(t);
    const ol = /^\d+\.\s+(.*)$/.exec(t);
    if (h) {
      fechaLista();
      out.push(
        <h4 key={`h${idx}`} style={{ margin: '12px 0 6px', fontSize: h[1].length === 1 ? 17 : 15 }}>
          {inline(h[2], `h${idx}`)}
        </h4>
      );
    } else if (ul || ol) {
      const ordenada = !!ol;
      if (!lista || lista.ordenada !== ordenada) {
        fechaLista();
        lista = { ordenada, itens: [] };
      }
      lista.itens.push((ul ?? ol)![1]);
    } else if (t === '') {
      fechaLista();
    } else {
      fechaLista();
      out.push(
        <p key={`p${idx}`} style={{ margin: '8px 0' }}>
          {inline(t, `p${idx}`)}
        </p>
      );
    }
  });
  fechaLista();
  return out;
}

/** Telas com passo a passo próprio; a mais específica vem primeiro. */
const ARTIGOS: [RegExp, string][] = [
  [/^\/bovinocultura\/campo/, 'campo'],
  [/^\/bovinocultura\/pesagem/, 'pesagem'],
  [/^\/bovinocultura\/sanidade/, 'sanidade'],
  [/^\/bovinocultura\/nutricao/, 'trato'],
  [/^\/bovinocultura\/compra/, 'compras'],
  [/^\/bovinocultura\/(romaneio|embarque)/, 'vendas'],
  [
    /^\/(bovinocultura|estoque|financeiro|admin|frota|compras|vendas|mercado|relatorios)(\/|$)/,
    '$1',
  ],
];

/** Artigo de ajuda da rota (public/ajuda/<nome>.md); sem artigo próprio, "inicio". */
export function slugDaAjuda(pathname: string): string {
  for (const [rota, artigo] of ARTIGOS) {
    const m = rota.exec(pathname);
    if (m) {
      return artigo === '$1' ? m[1] : artigo;
    }
  }
  return 'inicio';
}
