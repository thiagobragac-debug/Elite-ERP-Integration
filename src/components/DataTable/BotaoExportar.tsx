import React, { useEffect, useRef, useState } from 'react';
import { FileText } from 'lucide-react';

export type FormatoExportacao = 'csv' | 'excel' | 'pdf';

interface Props {
  aoExportar: (formato: FormatoExportacao) => void;
  desabilitado?: boolean;
}

const FORMATOS: { id: FormatoExportacao; rotulo: string }[] = [
  { id: 'csv', rotulo: 'Excel (.CSV)' },
  { id: 'excel', rotulo: 'Excel (.xlsx)' },
  { id: 'pdf', rotulo: 'PDF' },
];

/** Exportar da barra de filtros: um botão só, com os três formatos no menu. */
export const BotaoExportar: React.FC<Props> = ({ aoExportar, desabilitado = false }) => {
  const [aberto, setAberto] = useState(false);
  const caixa = useRef<HTMLDivElement>(null);

  useEffect(() => {
    if (!aberto) {
      return;
    }
    const fechar = (e: MouseEvent) => {
      if (!caixa.current?.contains(e.target as Node)) {
        setAberto(false);
      }
    };
    document.addEventListener('mousedown', fechar);
    return () => document.removeEventListener('mousedown', fechar);
  }, [aberto]);

  return (
    <div className="export-dropdown-container" ref={caixa}>
      <button
        type="button"
        className="icon-btn-secondary"
        title="Exportar"
        aria-expanded={aberto}
        disabled={desabilitado}
        onClick={() => setAberto((v) => !v)}
      >
        <FileText size={20} />
      </button>
      <div className={`export-menu ${aberto ? 'active' : ''}`}>
        {FORMATOS.map((f) => (
          <button
            key={f.id}
            type="button"
            disabled={desabilitado}
            onClick={() => {
              setAberto(false);
              aoExportar(f.id);
            }}
          >
            {f.rotulo}
          </button>
        ))}
      </div>
    </div>
  );
};
