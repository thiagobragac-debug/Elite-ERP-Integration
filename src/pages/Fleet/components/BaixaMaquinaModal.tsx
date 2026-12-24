import React, { useEffect, useState } from 'react';
import ReactDOM from 'react-dom';
import toast from 'react-hot-toast';
import { supabase } from '../../../lib/supabase';
import { getTodayStr } from '../../../utils/date';
import { lerTudo } from '../../../utils/supabasePaging';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { useTenant } from '../../../contexts/TenantContext';
import { CampoMoeda } from '../../../components/Form/CampoNumero';

const MOTIVOS = [
  { id: 'VENDA', rotulo: 'Venda' },
  { id: 'SUCATA', rotulo: 'Sucata' },
  { id: 'PERDA_TOTAL', rotulo: 'Perda total' },
  { id: 'DEVOLUCAO', rotulo: 'Devolução (alugada/comodato)' },
  { id: 'DOACAO', rotulo: 'Doação' },
];

const brl = (n: number) => n.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });

interface Props {
  maquina: { id: string; nome: string };
  onClose: () => void;
  onDone: () => void;
}

/** Baixa de máquina (FRO-04): motivo, data e, na venda, valor que vira título a receber. */
export const BaixaMaquinaModal: React.FC<Props> = ({ maquina, onClose, onDone }) => {
  const [motivo, setMotivo] = useState('VENDA');
  const [data, setData] = useState(getTodayStr());
  const [valor, setValor] = useState('');
  const [vencimento, setVencimento] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [compradorId, setCompradorId] = useState('');
  const [compradores, setCompradores] = useState<{ value: string; label: string }[]>([]);
  const { activeTenantId } = useTenant();

  useEffect(() => {
    if (motivo !== 'VENDA' || !activeTenantId) {
      return;
    }
    void lerTudo<any>(
      supabase
        .from('parceiros')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('is_customer', true)
        .is('deleted_at', null)
        .order('nome')
        .order('id')
    ).then(({ data: lista, error }) => {
      if (error) {
        toast.error('Não foi possível carregar os clientes. Feche e abra de novo.');
        return;
      }
      setCompradores((lista || []).map((p) => ({ value: p.id, label: p.nome })));
    });
  }, [motivo, activeTenantId]);

  const confirmar = async () => {
    const v = valor === '' ? null : Number(valor);
    if (motivo === 'VENDA' && !(v && v > 0)) {
      toast.error('Informe o valor da venda.');
      return;
    }
    if (motivo === 'VENDA' && !compradorId) {
      toast.error('Informe quem comprou a máquina.');
      return;
    }
    setSalvando(true);
    try {
      const { data: r, error } = await supabase.rpc('frota_baixar_maquina', {
        p_id: maquina.id,
        p_data: data,
        p_motivo: motivo,
        p_valor: v,
        ...(motivo === 'VENDA' ? { p_comprador_id: compradorId } : {}),
        p_vencimento: vencimento || null,
      });
      if (error) {
        throw error;
      }
      const resultado = (r as { resultado?: number | null } | null)?.resultado;
      toast.success(
        resultado == null
          ? 'Baixa registrada.'
          : `Baixa registrada. Resultado da venda: ${brl(Number(resultado))}.`
      );
      onDone();
    } catch (e: any) {
      toast.error(String(e?.message || 'Não foi possível dar baixa.'));
    } finally {
      setSalvando(false);
    }
  };

  return ReactDOM.createPortal(
    <div
      role="dialog"
      aria-modal="true"
      aria-label={`Dar baixa em ${maquina.nome}`}
      style={{
        position: 'fixed',
        inset: 0,
        zIndex: 1000,
        background: 'rgba(0,0,0,0.6)',
        display: 'flex',
        alignItems: 'center',
        justifyContent: 'center',
        padding: 16,
      }}
    >
      <div
        style={{
          width: 'min(440px, 100%)',
          background: 'hsl(var(--bg-card))',
          border: '1px solid hsl(var(--border))',
          borderRadius: 14,
          padding: 20,
          display: 'flex',
          flexDirection: 'column',
          gap: 12,
        }}
      >
        <h3 style={{ margin: 0 }}>Dar baixa: {maquina.nome}</h3>
        <label>
          <span className="tauze-label">Motivo</span>
          <select
            className="tauze-input"
            value={motivo}
            onChange={(e) => setMotivo(e.target.value)}
          >
            {MOTIVOS.map((m) => (
              <option key={m.id} value={m.id}>
                {m.rotulo}
              </option>
            ))}
          </select>
        </label>
        <label>
          <span className="tauze-label">Data da baixa</span>
          <input
            type="date"
            className="tauze-input"
            value={data}
            max={getTodayStr()}
            onChange={(e) => setData(e.target.value)}
          />
        </label>
        <label>
          <span className="tauze-label">
            Valor (R$){motivo === 'VENDA' ? '' : ' (opcional, ex.: indenização)'}
          </span>
          <CampoMoeda
            min="0"
            className="tauze-input"
            value={valor}
            onChange={(e) => setValor(e.target.value)}
          />
        </label>
        {motivo === 'VENDA' && (
          <div>
            <span className="tauze-label">Comprador</span>
            <SearchableSelect
              value={compradorId}
              onChange={(v: any) => setCompradorId(v)}
              placeholder="Selecione o cliente..."
              options={compradores}
            />
          </div>
        )}
        {motivo === 'VENDA' && (
          <label>
            <span className="tauze-label">Vencimento do recebimento (opcional)</span>
            <input
              type="date"
              className="tauze-input"
              value={vencimento}
              onChange={(e) => setVencimento(e.target.value)}
            />
          </label>
        )}
        <p style={{ margin: 0, fontSize: 13, opacity: 0.8 }}>
          {motivo === 'VENDA'
            ? 'A venda gera um título a receber no Financeiro.'
            : 'A máquina deixa de receber apontamentos e abastecimentos.'}
        </p>
        <div style={{ display: 'flex', gap: 8, justifyContent: 'flex-end' }}>
          <button type="button" className="glass-btn secondary" onClick={onClose}>
            Cancelar
          </button>
          <button type="button" className="primary-btn" disabled={salvando} onClick={confirmar}>
            {salvando ? 'Salvando...' : 'Confirmar baixa'}
          </button>
        </div>
      </div>
    </div>,
    document.body
  );
};
