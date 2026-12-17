import React, { useState, useEffect } from 'react';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { formatDateBR, getTodayStr } from '../../utils/date';
import { Undo2 } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../Layout/SidePanel';
import {
  estornarBaixa,
  traduzirErroFinanceiro,
  type TipoTitulo,
} from '../../pages/Finance/titulos';

interface EstornoBaixaModalProps {
  isOpen: boolean;
  onClose: () => void;
  onSuccess: () => void;
  tipo: TipoTitulo;
  titulo: { id: string; descricao?: string | null; valor_total?: number | string } | null;
}

/** Desfaz a baixa de um título: devolve o dinheiro à conta no extrato e reabre o título. */
export const EstornoBaixaModal: React.FC<EstornoBaixaModalProps> = ({
  isOpen,
  onClose,
  onSuccess,
  tipo,
  titulo,
}) => {
  const [motivo, setMotivo] = useState('');
  const [naDataOriginal, setNaDataOriginal] = useState(false);
  const [loading, setLoading] = useState(false);
  const isPayable = tipo === 'payable';
  const { activeTenantId } = useTenant();

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        setMotivo('');
        setNaDataOriginal(false);
      });
    }
  }, [isOpen]);

  // Data da última baixa em dinheiro e se o mês dela já foi fechado (FIN-16).
  const { data: original } = useQuery({
    queryKey: ['estorno_data_original', activeTenantId, tipo, titulo?.id],
    enabled: isOpen && !!titulo?.id && !!activeTenantId,
    queryFn: async () => {
      const { data: baixa } = await supabase
        .from('titulos_baixas')
        .select('data')
        .eq('tenant_id', activeTenantId as string)
        .eq('titulo_tipo', isPayable ? 'PAGAR' : 'RECEBER')
        .eq('titulo_id', titulo?.id as string)
        .eq('tipo', 'DINHEIRO')
        .eq('estornada', false)
        .order('created_at', { ascending: false })
        .limit(1)
        .maybeSingle();
      const dia = baixa?.data ? String(baixa.data).slice(0, 10) : null;
      if (!dia) {
        return null;
      }
      const [ano, mes] = dia.split('-').map(Number);
      const { data: fechados } = await supabase
        .from('periodos_contabeis')
        .select('id')
        .eq('tenant_id', activeTenantId as string)
        .eq('ano', ano)
        .eq('mes', mes)
        .eq('status', 'FECHADO')
        .limit(1);
      return { dia, fechado: (fechados || []).length > 0 };
    },
  });
  const podeDataOriginal = !!original && original.dia !== getTodayStr();

  const confirmar = async (e?: React.FormEvent) => {
    e?.preventDefault?.();
    if (!titulo) {
      return;
    }
    if (motivo.trim().length < 5) {
      toast.error('Informe o motivo do estorno (mínimo 5 caracteres).');
      return;
    }
    setLoading(true);
    try {
      const { error } = await estornarBaixa(
        tipo,
        titulo.id,
        motivo.trim(),
        undefined,
        naDataOriginal && podeDataOriginal && !original?.fechado ? original?.dia : undefined
      );
      if (error) {
        throw error;
      }
      toast.success('Baixa estornada: o título voltou para em aberto e a conta foi ajustada.');
      onSuccess();
      onClose();
    } catch (err) {
      toast.error(traduzirErroFinanceiro(err));
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={confirmar}
      title={isPayable ? 'Estornar pagamento' : 'Estornar recebimento'}
      subtitle={titulo?.descricao || ''}
      icon={Undo2}
      loading={loading}
      submitLabel="Confirmar estorno"
    >
      <section className="tauze-form-section">
        <p style={{ margin: '0 0 12px', fontSize: 13, lineHeight: 1.5 }}>
          O valor {isPayable ? 'volta' : 'sai'} da conta onde a baixa foi registrada (um lançamento
          de estorno entra no extrato) e o título volta para <strong>em aberto</strong>, podendo ser
          baixado de novo corretamente.
        </p>
        <div className="tauze-field-group">
          <label className="tauze-label">Motivo do estorno *</label>
          <textarea
            className="tauze-input"
            rows={3}
            maxLength={200}
            placeholder="Ex: pago na conta errada; boleto devolvido pelo banco"
            value={motivo}
            onChange={(e) => setMotivo(e.target.value)}
          />
        </div>
        {podeDataOriginal && (
          <label
            style={{
              display: 'flex',
              gap: 8,
              alignItems: 'flex-start',
              marginTop: 12,
              fontSize: 13,
              opacity: original?.fechado ? 0.6 : 1,
            }}
          >
            <input
              type="checkbox"
              checked={naDataOriginal && !original?.fechado}
              disabled={original?.fechado}
              onChange={(e) => setNaDataOriginal(e.target.checked)}
              style={{ marginTop: 2 }}
            />
            <span>
              Foi erro de lançamento: desfazer na data original ({formatDateBR(original?.dia)}).
              {original?.fechado
                ? ' Indisponível: esse mês já está fechado, então o estorno entra hoje.'
                : ' O extrato daquele mês fica como se a baixa não tivesse existido; sem marcar, o estorno entra hoje.'}
            </span>
          </label>
        )}
      </section>
    </SidePanel>
  );
};
