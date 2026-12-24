import React from 'react';
import { ArrowDown, ArrowUp, Plus, X } from 'lucide-react';
import { MODELOS_DE_PAINEL, type KpiDef } from '../kpiCatalog';
import './SeletorDeIndicadores.css';

/** PNL-04: escolha e ordem dos indicadores. Usado no próprio painel (por pessoa) e nas Configurações (padrão da empresa). */
export const SeletorDeIndicadores: React.FC<{
  disponiveis: KpiDef[];
  escolhidos: string[];
  onChange: (ids: string[]) => void;
}> = ({ disponiveis, escolhidos, onChange }) => {
  const porId = new Map(disponiveis.map((k) => [k.id, k]));
  const lista = escolhidos.map((id) => porId.get(id)).filter((k): k is KpiDef => !!k);
  const ids = lista.map((k) => k.id);
  const fora = disponiveis.filter((k) => !ids.includes(k.id));
  const mover = (i: number, passo: number) => {
    const nova = [...ids];
    [nova[i], nova[i + passo]] = [nova[i + passo], nova[i]];
    onChange(nova);
  };

  return (
    <div className="seletor-indicadores">
      <fieldset>
        <legend>Começar por um modelo</legend>
        <div className="seletor-modelos">
          {MODELOS_DE_PAINEL.map((m) => {
            const doModelo = m.ids.filter((id) => porId.has(id));
            return (
              <button
                key={m.nome}
                type="button"
                aria-pressed={doModelo.join() === ids.join()}
                onClick={() => onChange(doModelo)}
              >
                {m.nome}
              </button>
            );
          })}
        </div>
      </fieldset>

      <fieldset>
        <legend>No painel, nesta ordem</legend>
        {lista.length === 0 && <p>Nenhum escolhido: o painel usa o modelo Ciclo completo.</p>}
        <ol>
          {lista.map((k, i) => (
            <li key={k.id}>
              <span className="seletor-nome">
                <strong>{k.label}</strong>
                <small>{k.descricao}</small>
              </span>
              <button
                type="button"
                aria-label={`Subir ${k.label}`}
                disabled={i === 0}
                onClick={() => mover(i, -1)}
              >
                <ArrowUp size={16} />
              </button>
              <button
                type="button"
                aria-label={`Descer ${k.label}`}
                disabled={i === lista.length - 1}
                onClick={() => mover(i, 1)}
              >
                <ArrowDown size={16} />
              </button>
              <button
                type="button"
                aria-label={`Tirar ${k.label}`}
                onClick={() => onChange(ids.filter((id) => id !== k.id))}
              >
                <X size={16} />
              </button>
            </li>
          ))}
        </ol>
      </fieldset>

      {fora.length > 0 && (
        <fieldset>
          <legend>Fora do painel</legend>
          <ul>
            {fora.map((k) => (
              <li key={k.id}>
                <span className="seletor-nome">
                  <strong>{k.label}</strong>
                  <small>{k.descricao}</small>
                </span>
                <button
                  type="button"
                  aria-label={`Pôr ${k.label} no painel`}
                  onClick={() => onChange([...ids, k.id])}
                >
                  <Plus size={16} />
                </button>
              </li>
            ))}
          </ul>
        </fieldset>
      )}
    </div>
  );
};
