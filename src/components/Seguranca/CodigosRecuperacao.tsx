import React, { useState } from 'react';
import { Copy, Download } from 'lucide-react';

// Mostra os códigos de recuperação UMA vez. Cada código desliga a verificação em duas etapas se a
// pessoa perder o celular, então precisam ser guardados fora do aparelho.

interface Props {
  codigos: string[];
  rotuloConfirmar?: string;
  onConfirmar: () => void;
}

const caixa: React.CSSProperties = {
  display: 'grid',
  gridTemplateColumns: '1fr 1fr',
  gap: 8,
  padding: 14,
  borderRadius: 12,
  background: 'rgba(127,127,127,.12)',
  border: '1px solid rgba(127,127,127,.3)',
  fontFamily: "'JetBrains Mono', ui-monospace, monospace",
  fontSize: 15,
  letterSpacing: '0.06em',
  textAlign: 'center',
};

const botaoSecundario: React.CSSProperties = {
  display: 'inline-flex',
  alignItems: 'center',
  gap: 6,
  padding: '8px 12px',
  borderRadius: 10,
  border: '1px solid rgba(127,127,127,.4)',
  background: 'transparent',
  color: 'inherit',
  fontWeight: 700,
  fontSize: 13,
  cursor: 'pointer',
};

export const CodigosRecuperacao: React.FC<Props> = ({
  codigos,
  rotuloConfirmar = 'Continuar',
  onConfirmar,
}) => {
  const [guardei, setGuardei] = useState(false);
  const [copiado, setCopiado] = useState(false);
  const texto = codigos.join('\n');

  const copiar = async () => {
    try {
      await navigator.clipboard.writeText(texto);
      setCopiado(true);
      setTimeout(() => setCopiado(false), 2000);
    } catch {
      setCopiado(false);
    }
  };

  const baixar = () => {
    const blob = new Blob(
      [
        `Códigos de recuperação do Tauze ERP\nCada código vale uma vez. Guarde em lugar seguro.\n\n${texto}\n`,
      ],
      { type: 'text/plain;charset=utf-8' }
    );
    const url = URL.createObjectURL(blob);
    const a = document.createElement('a');
    a.href = url;
    a.download = 'codigos-de-recuperacao-tauze.txt';
    a.click();
    URL.revokeObjectURL(url);
  };

  return (
    <div style={{ display: 'grid', gap: 14, textAlign: 'left' }}>
      <p style={{ margin: 0, fontSize: 14, lineHeight: 1.5 }}>
        Se você perder o celular, cada um destes códigos libera o seu acesso uma vez. Anote ou salve
        em um lugar seguro — <strong>eles não aparecem de novo.</strong>
      </p>
      <div style={caixa} data-testid="codigos-recuperacao">
        {codigos.map((c) => (
          <code key={c}>{c}</code>
        ))}
      </div>
      <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap' }}>
        <button type="button" onClick={copiar} style={botaoSecundario}>
          <Copy size={14} /> {copiado ? 'Copiado' : 'Copiar'}
        </button>
        <button type="button" onClick={baixar} style={botaoSecundario}>
          <Download size={14} /> Baixar arquivo
        </button>
      </div>
      <label
        style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 14, cursor: 'pointer' }}
      >
        <input type="checkbox" checked={guardei} onChange={(e) => setGuardei(e.target.checked)} />
        Já guardei os códigos
      </label>
      <button
        type="button"
        onClick={onConfirmar}
        disabled={!guardei}
        style={{
          padding: '12px 16px',
          borderRadius: 12,
          border: 'none',
          background: '#16a34a',
          color: '#fff',
          fontWeight: 800,
          cursor: guardei ? 'pointer' : 'not-allowed',
          opacity: guardei ? 1 : 0.5,
        }}
      >
        {rotuloConfirmar}
      </button>
    </div>
  );
};
