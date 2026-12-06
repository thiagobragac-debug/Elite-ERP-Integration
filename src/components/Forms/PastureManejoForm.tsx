import React, { useState, useEffect } from 'react';
import { usePersistentState } from '../../hooks/usePersistentState';

import { Trees, Map, Calendar, Activity, Droplets, Zap, Target, Lock } from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useAuth } from '../../contexts/AuthContext';
import { useConfirm } from '../../contexts/ConfirmContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { logAudit } from '../../utils/audit';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import {
  ANIMAL_STATUS_ATIVO,
  PASTURE_STATUS,
  CARENCIA_PRODUTO_MAX_DIAS,
} from '../../constants/livestock';

/** Tipos de manejo que usam produto químico com carência de bula (dias informados pelo usuário). */
const TIPOS_COM_CARENCIA_PRODUTO = ['Herbicida', 'Defensivo'];

interface PastureManejoFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialPastureId?: string;
  actionId?: number;
}

/** '' = manter o status atual do pasto (padrão; só muda se o usuário escolher). */
type NovoStatus = '' | 'grazing' | 'resting' | 'degraded';

const STATUS_LABEL: Record<string, string> = {
  grazing: 'Pastejo',
  resting: 'Descanso',
  degraded: 'Degradado',
};

const todayIso = () =>
  new Date(Date.now() - new Date().getTimezoneOffset() * 60000).toISOString().split('T')[0];

const emptyForm = (pastoId = '') => ({
  pasto_id: pastoId,
  tipo_manejo: 'Adubação',
  data_manejo: todayIso(),
  novo_status: '' as NovoStatus,
  carencia_dias: '',
  observacoes: '',
});

export const PastureManejoForm: React.FC<PastureManejoFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialPastureId,
}) => {
  const { activeTenantId } = useTenant();
  const { applyFarmFilter, activeFarmId, isGlobalMode } = useFarmFilter();
  const { user } = useAuth();
  const { confirm } = useConfirm();
  const [loading, setLoading] = useState(false);
  const [pastures, setPastures] = useState<any[]>([]);

  const [formData, setFormData] = usePersistentState(
    'PastureManejoForm_formData',
    emptyForm(initialPastureId)
  );

  const canFetch = !!activeTenantId && (!!activeFarmId || isGlobalMode);

  useEffect(() => {
    if (isOpen) {
      setFormData(emptyForm(initialPastureId));
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [initialPastureId, isOpen]);

  const fetchPastures = async () => {
    const { data, error } = await applyFarmFilter(
      supabase
        .from('pastos')
        .select('*')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome')
    );
    if (error) {
      console.error('[PastureManejoForm] fetchPastures:', error);
      toast.error('Não foi possível carregar os pastos.');
      return;
    }
    if (data) {
      setPastures(data);
    }
  };

  useEffect(() => {
    if (isOpen && canFetch) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carga inicial ao abrir o painel
      fetchPastures();
    }
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [isOpen, activeFarmId, isGlobalMode, activeTenantId]);

  const selectedPasture = pastures.find((p) => p.id === formData.pasto_id);
  const emReforma = selectedPasture?.status === PASTURE_STATUS.RENOVATION;

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    if (!formData.pasto_id || !selectedPasture) {
      toast.error('Selecione o pasto que recebeu o manejo.');
      return;
    }
    if (!formData.data_manejo) {
      toast.error('Informe a data da intervenção.');
      return;
    }
    if (formData.data_manejo > todayIso()) {
      toast.error('A data da intervenção não pode ser futura.');
      return;
    }
    const comCarenciaProduto = TIPOS_COM_CARENCIA_PRODUTO.includes(formData.tipo_manejo);
    const carenciaDias = parseInt(String(formData.carencia_dias), 10);
    if (comCarenciaProduto && !(carenciaDias >= 1 && carenciaDias <= CARENCIA_PRODUTO_MAX_DIAS)) {
      toast.error(
        `Informe a carência do produto em dias, conforme a bula (1 a ${CARENCIA_PRODUTO_MAX_DIAS}).`
      );
      return;
    }
    if (emReforma && formData.novo_status) {
      // Em reforma o status é controlado pelo fluxo de Reforma; não pode ser trocado aqui.
      toast.error('Este pasto está em reforma. Conclua a reforma para alterar o status.');
      return;
    }

    setLoading(true);
    try {
      // Descanso/degradado com animais dentro é inconsistência: pede confirmação explícita.
      if (formData.novo_status === 'resting' || formData.novo_status === 'degraded') {
        const { count } = await supabase
          .from('animais')
          .select('*', { count: 'exact', head: true })
          .eq('tenant_id', activeTenantId)
          .eq('pasto_id', formData.pasto_id)
          .in('status', ANIMAL_STATUS_ATIVO as unknown as string[]);

        if (count && count > 0) {
          const ok = await confirm({
            title: `Pasto "${selectedPasture.nome}" tem animais`,
            description: `Há ${count} ${count === 1 ? 'animal alocado' : 'animais alocados'} neste pasto. Marcá-lo como ${STATUS_LABEL[formData.novo_status]} sem remanejá-los deixa a lotação inconsistente. Confirmar mesmo assim?`,
            confirmText: 'Confirmar mesmo assim',
            cancelText: 'Voltar',
            variant: 'warning',
          });
          if (!ok) {
            return;
          }
        }
      }

      const update: Record<string, any> = {};
      if (formData.novo_status) {
        update.status = formData.novo_status;
      }
      // A última adubação nunca "volta no tempo": lançar manejo retroativo não apaga uma data mais nova.
      if (formData.tipo_manejo === 'Adubação') {
        const atual: string | null = selectedPasture.data_ultima_fertilizacao;
        if (!atual || formData.data_manejo >= atual) {
          update.data_ultima_fertilizacao = formData.data_manejo;
        }
      }
      // Carência do produto (herbicida/defensivo): fim = data da aplicação + dias da bula.
      // Nunca encurta uma carência que já termina mais tarde.
      if (comCarenciaProduto) {
        const [y, m, d] = formData.data_manejo.split('-').map(Number);
        const fim = new Date(y, m - 1, d + carenciaDias);
        const fimIso = `${fim.getFullYear()}-${String(fim.getMonth() + 1).padStart(2, '0')}-${String(fim.getDate()).padStart(2, '0')}`;
        const atualFim: string | null = selectedPasture.carencia_ate ?? null;
        if (!atualFim || fimIso > atualFim) {
          update.carencia_ate = fimIso;
        }
      }

      if (Object.keys(update).length > 0) {
        const { error } = await supabase
          .from('pastos')
          .update(update)
          .eq('id', formData.pasto_id)
          .eq('tenant_id', activeTenantId);
        if (error) {
          throw error;
        }
      }

      if (activeTenantId) {
        const statusTxt = formData.novo_status
          ? `Status da área: ${STATUS_LABEL[formData.novo_status]}.`
          : 'Status da área mantido.';
        await logAudit({
          tenant_id: activeTenantId,
          user_id: user?.id,
          action: 'MANEJO',
          entity: 'pastos',
          entity_id: formData.pasto_id,
          description: `Manejo de Pastagem: ${formData.tipo_manejo} realizado em ${new Date(`${formData.data_manejo}T12:00:00`).toLocaleDateString('pt-BR')} no pasto "${selectedPasture.nome}". ${statusTxt} Obs: ${formData.observacoes || 'Nenhuma'}`,
          new_data: {
            ...(formData.novo_status ? { status: formData.novo_status } : {}),
            tipo_manejo: formData.tipo_manejo,
            data_manejo: formData.data_manejo,
            ...(comCarenciaProduto
              ? {
                  carencia_dias: carenciaDias,
                  carencia_ate: update.carencia_ate ?? selectedPasture.carencia_ate,
                }
              : {}),
            observacoes: formData.observacoes,
          },
        });
      }

      toast.success('✅ Manejo registrado.');
      onSubmit(formData);
      onClose();
    } catch (err: any) {
      console.error(err);
      toast.error(`❌ Erro ao registrar manejo: ${err?.message || 'tente novamente'}`);
    } finally {
      setLoading(false);
    }
  };

  const statusOption = (value: NovoStatus, label: string, Icon: React.ElementType) => (
    <div
      className={`tauze-form-radio-item ${formData.novo_status === value ? 'active' : ''}`}
      onClick={() => !emReforma && setFormData({ ...formData, novo_status: value })}
      style={emReforma ? { opacity: 0.5, cursor: 'not-allowed' } : undefined}
    >
      <Icon size={16} />
      <span>{label}</span>
    </div>
  );

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={handleSubmit}
      title="Lançar Manejo de Pastagem"
      subtitle="Registre intervenções técnicas e controle o ciclo de descanso das áreas."
      icon={Target}
      loading={loading}
      submitLabel="Confirmar Manejo"
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Dados da Intervenção</h4>
        </div>

        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Map size={14} /> Selecionar Pasto / Piquete
            </label>
            <SearchableSelect
              value={formData.pasto_id}
              onChange={(val: any) => setFormData({ ...formData, pasto_id: val })}
              options={[
                { value: ``, label: `Selecione a área alvo...` },
                ...(pastures || []).map((p) => ({ value: String(p.id), label: String(p.nome) })),
              ]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Zap size={14} /> Tipo de Manejo
            </label>
            <SearchableSelect
              value={formData.tipo_manejo}
              onChange={(val: any) => setFormData({ ...formData, tipo_manejo: val })}
              options={[
                { value: `Adubação`, label: `Adubação` },
                { value: `Calagem`, label: `Calagem` },
                { value: `Roçada`, label: `Roçada` },
                { value: `Herbicida`, label: `Herbicida` },
                { value: `Defensivo`, label: `Defensivo (inseticida/fungicida)` },
              ]}
            />
          </div>

          {TIPOS_COM_CARENCIA_PRODUTO.includes(formData.tipo_manejo) && (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <Lock size={14} /> Carência do produto (dias){' '}
                <span style={{ color: 'var(--danger, #ef4444)' }}>*</span>
              </label>
              <input
                type="number"
                min={1}
                max={CARENCIA_PRODUTO_MAX_DIAS}
                className="tauze-input"
                placeholder="Conforme a bula do produto (ex.: 14)"
                value={formData.carencia_dias}
                onChange={(e) => setFormData({ ...formData, carencia_dias: e.target.value })}
              />
              <p style={{ margin: '6px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                O pasto fica bloqueado para entrada de animais até o fim da carência (data da
                aplicação + dias).
              </p>
            </div>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data da Intervenção
            </label>
            <DateInput
              type="date"
              className="tauze-input"
              value={formData.data_manejo}
              max={todayIso()}
              onChange={(e) => setFormData({ ...formData, data_manejo: e.target.value })}
              required
            />
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Activity size={14} /> Status da Área após o manejo
            </label>
            <div
              className="tauze-form-radio-group"
              style={{ gridTemplateColumns: 'repeat(4, 1fr)' }}
            >
              {statusOption('', 'Manter', Lock)}
              {statusOption('grazing', 'Pastejo', Trees)}
              {statusOption('resting', 'Descanso', Calendar)}
              {statusOption('degraded', 'Degradado', Droplets)}
            </div>
            <p style={{ margin: '6px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
              {emReforma
                ? 'Pasto em reforma: o status só muda ao concluir a reforma.'
                : 'Por padrão o status atual do pasto não é alterado.'}
            </p>
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <Activity size={14} /> Observações de Manejo
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              placeholder="Ex: Utilizado 200kg/ha de ureia, praga identificada: cigarrinha..."
              value={formData.observacoes}
              onChange={(e) => setFormData({ ...formData, observacoes: e.target.value })}
              style={{ minHeight: '80px', padding: '12px' }}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
