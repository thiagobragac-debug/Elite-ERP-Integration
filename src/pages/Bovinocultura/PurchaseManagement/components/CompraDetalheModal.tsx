import React from 'react';
import { FileText, Printer } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../../components/Layout/SidePanel';
import { htmlImpressaoCompra, montarResumoCompra } from '../utils/compraResumo';

interface CompraDetalheModalProps {
  isOpen: boolean;
  compra: any | null;
  fazendaNome?: string;
  onClose: () => void;
}

export const CompraDetalheModal: React.FC<CompraDetalheModalProps> = ({
  isOpen,
  compra,
  fazendaNome,
  onClose,
}) => {
  const secoes = montarResumoCompra(compra);

  const imprimir = () => {
    const janela = window.open('', '_blank', 'width=900,height=700');
    if (!janela) {
      toast.error('O navegador bloqueou a janela de impressão. Libere pop-ups para este site.');
      return;
    }
    janela.document.open();
    janela.document.write(htmlImpressaoCompra(compra, fazendaNome));
    janela.document.close();
    janela.focus();
    janela.print();
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title="Detalhes da compra"
      subtitle={compra?.nota_fiscal ? `NF ${compra.nota_fiscal}` : 'Resumo da negociação'}
      icon={FileText}
      size="large"
      isReadOnly
      hideSubmit
      cancelLabel="Fechar"
      customFooter={
        <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end', width: '100%' }}>
          <button type="button" className="secondary-btn" onClick={onClose}>
            Fechar
          </button>
          <button type="button" className="primary-btn" onClick={imprimir} disabled={!compra}>
            <Printer size={16} /> Imprimir
          </button>
        </div>
      }
    >
      <div style={{ gridColumn: 'span 4', display: 'flex', flexDirection: 'column', gap: 18 }}>
        {secoes.length === 0 ? (
          <p style={{ color: 'hsl(var(--text-muted))' }}>Sem dados para exibir.</p>
        ) : (
          secoes.map((s) => (
            <section key={s.titulo}>
              <h4
                style={{
                  fontSize: 12,
                  fontWeight: 700,
                  textTransform: 'uppercase',
                  letterSpacing: '0.06em',
                  color: 'hsl(var(--text-muted))',
                  margin: '0 0 8px',
                }}
              >
                {s.titulo}
              </h4>
              <div style={{ display: 'flex', flexDirection: 'column' }}>
                {s.linhas.map((l) => (
                  <div
                    key={l.rotulo}
                    style={{
                      display: 'flex',
                      justifyContent: 'space-between',
                      gap: 16,
                      padding: '6px 0',
                      borderBottom: '1px solid hsl(var(--border) / 0.4)',
                    }}
                  >
                    <span style={{ color: 'hsl(var(--text-muted))', fontSize: 13 }}>
                      {l.rotulo}
                    </span>
                    <strong style={{ fontSize: 14, textAlign: 'right' }}>{l.valor}</strong>
                  </div>
                ))}
              </div>
            </section>
          ))
        )}
      </div>
    </SidePanel>
  );
};
