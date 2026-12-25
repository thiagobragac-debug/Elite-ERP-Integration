import React, { useState } from 'react';
import ReactDOM from 'react-dom';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { agruparRendimento, type AgruparPor } from '../../../utils/rendimentoAbate';
import { lerTudo } from '../../../utils/supabasePaging';

interface Props {
  isOpen: boolean;
  onClose: () => void;
}

const fmtKg = (v: number) => `${v.toLocaleString('pt-BR', { maximumFractionDigits: 0 })} kg`;
const fmtReais = (v: number) => v.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/** Rendimento de carcaça por lote ou fornecedor de origem: mostra qual boi magro rendeu mais (ROM-04). */
export const RendimentoAbateModal: React.FC<Props> = ({ isOpen, onClose }) => {
  const [por, setPor] = useState<AgruparPor>('fornecedor');

  const { data: linhas = [], isLoading } = useQuery({
    queryKey: ['vw_rendimento_abate'],
    queryFn: async () => {
      const { data, error } = await lerTudo(
        supabase
          .from('vw_rendimento_abate')
          .select('brinco, lote_nome, fornecedor_nome, peso_embarque, peso_carcaca_kg, valor_bruto')
          .order('romaneio_id')
          .order('animal_id')
      );
      if (error) {
        throw error;
      }
      return data ?? [];
    },
    enabled: isOpen,
    staleTime: 60 * 1000,
  });

  if (!isOpen) {
    return null;
  }
  const grupos = agruparRendimento(linhas, por);

  return ReactDOM.createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-labelledby="rendimento-abate-title"
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 10000,
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        background: 'hsl(0 0% 0% / 0.5)',
        padding: '16px',
      }}
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) {
          onClose();
        }
      }}
    >
      <div
        style={{
          width: '100%',
          maxWidth: '720px',
          maxHeight: '90vh',
          overflowY: 'auto',
          background: 'hsl(var(--bg-card, var(--bg-main)))',
          border: '1px solid hsl(var(--border))',
          borderRadius: '18px',
          padding: '22px',
          display: 'flex',
          flexDirection: 'column',
          gap: '14px',
        }}
      >
        <h3
          id="rendimento-abate-title"
          style={{ margin: 0, fontSize: '16px', fontWeight: 800, color: 'hsl(var(--text-main))' }}
        >
          Rendimento de carcaça
        </h3>
        <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
          Carcaça ÷ peso de embarque dos animais com acerto por animal, ponderado pelo peso. Mostra
          qual origem rendeu mais. O acerto por categoria não informa a carcaça de cada animal, por
          isso não entra aqui.
        </p>
        <div style={{ display: 'flex', gap: '8px' }}>
          {(['fornecedor', 'lote'] as AgruparPor[]).map((k) => (
            <button
              key={k}
              type="button"
              onClick={() => setPor(k)}
              aria-pressed={por === k}
              style={{
                padding: '6px 12px',
                borderRadius: '10px',
                border: '1px solid hsl(var(--border))',
                fontWeight: 700,
                background: por === k ? 'hsl(var(--primary) / 0.15)' : 'transparent',
                color: 'hsl(var(--text-main))',
                cursor: 'pointer',
              }}
            >
              {k === 'fornecedor' ? 'Por fornecedor' : 'Por lote'}
            </button>
          ))}
        </div>
        {isLoading ? (
          <p style={{ color: 'hsl(var(--text-muted))' }}>Carregando…</p>
        ) : grupos.length === 0 ? (
          <p style={{ color: 'hsl(var(--text-muted))' }}>
            Ainda não há acerto por animal com peso de carcaça.
          </p>
        ) : (
          <table className="tabela-quadro">
            <thead>
              <tr style={{ textAlign: 'left', color: 'hsl(var(--text-muted))' }}>
                <th>{por === 'fornecedor' ? 'Fornecedor' : 'Lote'}</th>
                <th>Cab.</th>
                <th>Embarque</th>
                <th>Carcaça</th>
                <th>Rendimento</th>
                <th>Valor bruto</th>
              </tr>
            </thead>
            <tbody>
              {grupos.map((g) => (
                <tr key={g.nome} style={{ borderTop: '1px solid hsl(var(--border))' }}>
                  <td style={{ padding: '6px 0', fontWeight: 700 }}>{g.nome}</td>
                  <td>{g.cabecas}</td>
                  <td>{fmtKg(g.pesoEmbarqueKg)}</td>
                  <td>{fmtKg(g.carcacaKg)}</td>
                  <td style={{ fontWeight: 800 }}>
                    {g.rendimentoPct === null
                      ? '—'
                      : `${g.rendimentoPct.toLocaleString('pt-BR', { minimumFractionDigits: 1, maximumFractionDigits: 2 })}%`}
                  </td>
                  <td>{fmtReais(g.valorBruto)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        <button
          type="button"
          onClick={onClose}
          style={{
            alignSelf: 'flex-end',
            padding: '8px 16px',
            borderRadius: '10px',
            cursor: 'pointer',
          }}
        >
          Fechar
        </button>
      </div>
    </div>,
    document.body
  );
};
