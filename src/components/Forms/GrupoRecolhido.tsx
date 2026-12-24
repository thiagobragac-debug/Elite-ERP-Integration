import React, { useCallback, useId, useState } from 'react';
import { ChevronDown } from 'lucide-react';
import './GrupoRecolhido.css';

/** Quais blocos do formulário estão abertos. `sugeridos` abrem sozinhos até a pessoa mexer neles. */
export function useGruposRecolhidos(sugeridos: string[] = []) {
  const [mexidos, setMexidos] = useState<Record<string, boolean>>({});
  const aberto = (id: string) => mexidos[id] ?? sugeridos.includes(id);
  const alternar = (id: string) => setMexidos((m) => ({ ...m, [id]: !aberto(id) }));
  /** Erro num campo escondido: abre o bloco para a pessoa enxergar o que corrigir. */
  const abrir = useCallback((id: string) => setMexidos((m) => ({ ...m, [id]: true })), []);
  return {
    aberto,
    alternar,
    abrir,
    grupo: (id: string) => ({ aberto: aberto(id), aoAlternar: () => alternar(id) }),
  };
}

/** Quantos campos fogem do valor de fábrica (vazio, zero ou desmarcado). */
export const contarPreenchidos = (dados: Record<string, unknown>, campos: string[]): number =>
  campos.filter((c) => {
    const v = dados[c];
    if (Array.isArray(v)) {
      return v.length > 0;
    }
    if (v && typeof v === 'object') {
      return Object.keys(v).length > 0;
    }
    return !(v === undefined || v === null || v === '' || v === '0' || v === 0 || v === false);
  }).length;

/** Bloco de campos opcionais: fechado mostra só o título, para que serve e quantos já têm valor. */
export const GrupoRecolhido: React.FC<{
  titulo: string;
  ajuda?: string;
  preenchidos?: number;
  aberto: boolean;
  aoAlternar: () => void;
  children: React.ReactNode;
}> = ({ titulo, ajuda, preenchidos = 0, aberto, aoAlternar, children }) => {
  const id = useId();
  return (
    <section className={`grupo-recolhido${aberto ? ' aberto' : ''}`}>
      <button type="button" aria-expanded={aberto} aria-controls={id} onClick={aoAlternar}>
        <span className="grupo-recolhido-titulo">
          <strong>{titulo}</strong>
          {ajuda && <small>{ajuda}</small>}
        </span>
        {preenchidos > 0 && (
          <span className="grupo-recolhido-conta">
            {preenchidos === 1 ? '1 preenchido' : `${preenchidos} preenchidos`}
          </span>
        )}
        <ChevronDown size={18} aria-hidden="true" />
      </button>
      <div id={id} hidden={!aberto} className="grupo-recolhido-corpo">
        {aberto && children}
      </div>
    </section>
  );
};
