/** FIN-14: prorrogar o vencimento de um título em aberto, com motivo (auditado) e juros opcional. */
import React, { useState } from 'react';
import { CalendarClock } from 'lucide-react';
import { useQueryClient } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { DateInput } from '../../../components/Form/DateInput';
import { supabase } from '../../../lib/supabase';
import { formatDateBR } from '../../../utils/date';
import { traduzirErroFinanceiro } from '../titulos';
import { validarProrrogacao } from '../recorrencia';
import type { Account } from './types';
import { CampoMoeda } from '../../../components/Form/CampoNumero';

export const ProrrogarPanel: React.FC<{
  titulo: Account | null;
  onClose: () => void;
  tipo?: 'PAGAR' | 'RECEBER';
}> = ({ titulo, onClose, tipo = 'PAGAR' }) => {
  const queryClient = useQueryClient();
  const [data, setData] = useState('');
  const [motivo, setMotivo] = useState('');
  const [juros, setJuros] = useState('');
  const [salvando, setSalvando] = useState(false);
  const [aberto, setAberto] = useState<string | null>(null);

  // limpa ao trocar de título (ajuste durante a renderização, sem efeito)
  if (aberto !== (titulo?.id ?? null)) {
    setAberto(titulo?.id ?? null);
    setData('');
    setMotivo('');
    setJuros('');
  }

  const salvar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!titulo) {
      return;
    }
    const valorJuros = Number(juros.replace(',', '.') || 0);
    const erro = validarProrrogacao(titulo.data_vencimento, data, motivo, valorJuros);
    if (erro) {
      toast.error(erro);
      return;
    }
    setSalvando(true);
    const { error } = await supabase.rpc(
      (tipo === 'RECEBER'
        ? 'financeiro_prorrogar_recebimento'
        : 'financeiro_prorrogar_titulo') as any,
      { p_id: titulo.id, p_vencimento: data, p_motivo: motivo.trim(), p_juros: valorJuros } as any
    );
    setSalvando(false);
    if (error) {
      toast.error(
        error.code === 'PGRST202'
          ? 'Prorrogação ainda não disponível neste banco.'
          : traduzirErroFinanceiro(error)
      );
      return;
    }
    queryClient.invalidateQueries({ queryKey: ['report'] });
    toast.success('Vencimento prorrogado.');
    onClose();
  };

  return (
    <SidePanel
      size="small"
      isOpen={!!titulo}
      onClose={onClose}
      onSubmit={salvar}
      loading={salvando}
      title="Prorrogar vencimento"
      subtitle={
        titulo ? `${titulo.descricao} · vence em ${formatDateBR(titulo.data_vencimento)}` : ''
      }
      icon={CalendarClock}
      submitLabel="Prorrogar"
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: 16 }}>
        <div className="tauze-field-group">
          <label className="tauze-label">Novo vencimento *</label>
          <DateInput
            className="tauze-input"
            type="date"
            value={data}
            onChange={(e) => setData(e.target.value)}
          />
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label">Juros/acréscimo (R$, opcional)</label>
          <CampoMoeda
            className="tauze-input"
            min="0"
            value={juros}
            onChange={(e) => setJuros(e.target.value)}
          />
        </div>
        <div className="tauze-field-group">
          <label className="tauze-label">Motivo *</label>
          <textarea
            className="tauze-input"
            rows={3}
            maxLength={500}
            placeholder="Ex.: prazo renegociado com o fornecedor"
            value={motivo}
            onChange={(e) => setMotivo(e.target.value)}
          />
        </div>
      </div>
    </SidePanel>
  );
};
