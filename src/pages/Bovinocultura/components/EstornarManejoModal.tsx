import { quantia } from '../../../utils/format';
import React, { useEffect, useState } from 'react';
import { Undo2, FileText } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { SearchableSelect } from '../../../components/Forms/SearchableSelect';
import { supabase } from '../../../lib/supabase';

interface ManejoLinha {
  id: string;
  tipo: string;
  data_manejo: string;
  quantidade: number | null;
  unidade: string | null;
  custo_total: number | null;
  horas_maquina: number | null;
  altura_cm: number | null;
}

interface Props {
  isOpen: boolean;
  onClose: () => void;
  onDone: () => void;
  pasto: { id: string; nome: string } | null;
  tenantId: string | null;
}

const ROTULO: Record<string, string> = {
  ADUBACAO: 'Adubação',
  CALAGEM: 'Calagem',
  ROCADA: 'Roçada',
  HERBICIDA: 'Herbicida',
  DEFENSIVO: 'Defensivo',
  MEDICAO_ALTURA: 'Medição de altura',
  OUTRO: 'Outro',
};

const rotuloManejo = (m: ManejoLinha): string => {
  const data = new Date(`${m.data_manejo}T12:00:00`).toLocaleDateString('pt-BR');
  const partes = [`${data} · ${ROTULO[m.tipo] ?? m.tipo}`];
  if (m.quantidade) {
    partes.push(`${quantia(m.quantidade)} ${m.unidade || ''}`.trim());
  }
  if (Number(m.custo_total) > 0) {
    partes.push(
      Number(m.custo_total).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })
    );
  }
  if (m.horas_maquina) {
    partes.push(`${Number(m.horas_maquina)} h de máquina`);
  }
  if (m.altura_cm) {
    partes.push(`${Number(m.altura_cm)} cm`);
  }
  return partes.join(' · ');
};

/**
 * Estorna um manejo de pastagem: o insumo volta ao estoque (contra-lançamento), as horas de máquina saem
 * da Frota e o pasto recupera a última adubação/carência. O manejo some das listas, mas fica no histórico.
 */
export const EstornarManejoModal: React.FC<Props> = ({
  isOpen,
  onClose,
  onDone,
  pasto,
  tenantId,
}) => {
  const [manejos, setManejos] = useState<ManejoLinha[]>([]);
  const [carregando, setCarregando] = useState(false);
  const [manejoId, setManejoId] = useState('');
  const [motivo, setMotivo] = useState('');
  const [salvando, setSalvando] = useState(false);

  useEffect(() => {
    if (!isOpen || !pasto || !tenantId) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- reinicia o painel a cada abertura
    setManejoId('');
    setMotivo('');
    setCarregando(true);
    let ativo = true;
    (async () => {
      const { data, error } = await supabase
        .from('pasto_manejos')
        .select('id, tipo, data_manejo, quantidade, unidade, custo_total, horas_maquina, altura_cm')
        .eq('tenant_id', tenantId)
        .eq('pasto_id', pasto.id)
        .is('deleted_at', null)
        .order('data_manejo', { ascending: false })
        .order('created_at', { ascending: false })
        .limit(30);
      if (!ativo) {
        return;
      }
      setCarregando(false);
      if (error) {
        toast.error('Não foi possível carregar os manejos do pasto.');
        return;
      }
      setManejos((data as ManejoLinha[]) || []);
    })();
    return () => {
      ativo = false;
    };
  }, [isOpen, pasto, tenantId]);

  const submit = async () => {
    if (!manejoId) {
      toast.error('Escolha o manejo a estornar.');
      return;
    }
    if (!motivo.trim()) {
      toast.error('Informe o motivo do estorno.');
      return;
    }
    setSalvando(true);
    try {
      const { data, error } = await supabase.rpc('estornar_manejo_pasto', {
        p_manejo_id: manejoId,
        p_motivo: motivo.trim(),
      });
      if (error) {
        throw error;
      }
      const r = data as { success?: boolean; error?: string; insumo_devolvido?: boolean } | null;
      if (!r?.success) {
        toast.error(r?.error || 'Não foi possível estornar o manejo.');
        return;
      }
      toast.success(
        r.insumo_devolvido ? 'Manejo estornado. O insumo voltou ao estoque.' : 'Manejo estornado.'
      );
      onDone();
      onClose();
    } catch (err: unknown) {
      toast.error((err as { message?: string })?.message || 'Erro ao estornar o manejo.');
    } finally {
      setSalvando(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e: React.FormEvent) => {
        e.preventDefault();
        submit();
      }}
      title="Estornar manejo"
      subtitle={pasto ? `Pasto ${pasto.nome}` : ''}
      icon={Undo2}
      loading={salvando}
      submitLabel="Estornar manejo"
    >
      <section className="tauze-form-section">
        <div className="tauze-input-grid grid-col-1">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Undo2 size={14} /> Manejo
            </label>
            <SearchableSelect
              value={manejoId}
              onChange={(v: string) => setManejoId(v)}
              options={[
                {
                  value: '',
                  label: carregando
                    ? 'Carregando...'
                    : manejos.length === 0
                      ? 'Nenhum manejo registrado neste pasto'
                      : 'Selecione o manejo...',
                },
                ...manejos.map((m) => ({ value: m.id, label: rotuloManejo(m) })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Motivo do estorno
            </label>
            <textarea
              className="tauze-input"
              rows={3}
              value={motivo}
              onChange={(e) => setMotivo(e.target.value)}
              placeholder="Ex.: lançado no pasto errado"
            />
          </div>
          <p style={{ fontSize: 11, opacity: 0.75 }}>
            O insumo volta ao estoque pelo custo original, as horas de máquina saem da Frota e a
            última adubação e a carência do pasto voltam ao que eram. O histórico guarda o estorno.
          </p>
        </div>
      </section>
    </SidePanel>
  );
};
