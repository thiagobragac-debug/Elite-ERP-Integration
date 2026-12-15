import React, { useState } from 'react';
import toast from 'react-hot-toast';
import { Receipt, Check } from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import {
  ContaPagarCampos,
  contaPagarInicial,
  faltaNaContaPagar,
  type DadosContaPagar,
} from '../../../components/Forms/ContaPagarCampos';
import { rotuloTipoOS } from '../../../utils/manutencaoFrota';

interface OSPayablePanelProps {
  /** OS para a qual se vai gerar a conta a pagar; null = painel fechado */
  order: any;
  onClose: () => void;
  onConfirm: (data: DadosContaPagar) => void;
  isSaving: boolean;
}

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

/**
 * Gera a conta a pagar de uma OS que foi concluída sem título (ex.: a nota da oficina chegou
 * depois). O valor é o que a OS deve a terceiros: peças e serviços de fora + mão de obra.
 * A tela monta o componente com `key={order.id}`, então cada OS abre com os próprios dados.
 */
export const OSPayablePanel: React.FC<OSPayablePanelProps> = ({
  order,
  onClose,
  onConfirm,
  isSaving,
}) => {
  const [dados, setDados] = useState<DadosContaPagar>(contaPagarInicial(order?.fornecedor_id));

  if (!order) {
    return null;
  }

  const fora = Number(order.custo_pecas_externas || 0);
  const maoObra = Number(order.custo_mao_obra || 0);

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const falta = faltaNaContaPagar(dados, 'a oficina ou o fornecedor');
    if (falta) {
      toast.error(falta);
      return;
    }
    onConfirm(dados);
  };

  return (
    <SidePanel
      isOpen={!!order}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Gerar conta a pagar"
      subtitle={`${order.maquinas?.nome || 'Máquina'} · ${rotuloTipoOS(order.tipo)}`}
      icon={Receipt}
      loading={isSaving}
      submitLabel="Gerar conta a pagar"
      iconSubmit={Check}
    >
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <p style={{ margin: '0 0 16px', fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
          {order.descricao || 'Sem descrição.'}
        </p>

        <div
          style={{
            display: 'flex',
            justifyContent: 'space-between',
            alignItems: 'center',
            gap: '16px',
            padding: '14px 16px',
            marginBottom: '20px',
            borderRadius: '12px',
            border: '1px solid hsl(var(--border))',
            background: 'hsl(var(--bg-main))',
          }}
        >
          <div style={{ fontSize: '12px', color: 'hsl(var(--text-muted))', lineHeight: 1.6 }}>
            <div>Peças e serviços de fora: {brl(fora)}</div>
            <div>Mão de obra: {brl(maoObra)}</div>
            <div>As peças do almoxarifado não entram: já foram pagas na compra.</div>
          </div>
          <div style={{ textAlign: 'right' }}>
            <div
              style={{
                fontSize: '11px',
                fontWeight: 700,
                color: 'hsl(var(--text-muted))',
                textTransform: 'uppercase',
              }}
            >
              Valor do título
            </div>
            <div style={{ fontSize: '20px', fontWeight: 900, color: '#3b82f6' }}>
              {brl(fora + maoObra)}
            </div>
          </div>
        </div>

        <ContaPagarCampos
          valor={dados}
          onChange={setDados}
          rotuloFornecedor="Oficina / fornecedor"
          comDocumento
        />
      </section>
    </SidePanel>
  );
};
