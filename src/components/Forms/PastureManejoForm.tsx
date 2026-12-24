import { quantia } from '../../utils/format';
import { lerTudo } from '../../utils/supabasePaging';
import React, { useState, useEffect } from 'react';

import {
  Trees,
  Map,
  Calendar,
  Activity,
  Droplets,
  Zap,
  Target,
  Lock,
  Package,
  Ruler,
} from 'lucide-react';
import toast from 'react-hot-toast';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useConfirm } from '../../contexts/ConfirmContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { SearchableSelect } from './SearchableSelect';
import { DateInput } from '../../components/Form/DateInput';
import {
  ANIMAL_STATUS_ATIVO,
  PASTURE_STATUS,
  CARENCIA_PRODUTO_MAX_DIAS,
} from '../../constants/livestock';
import { hojeBrasilia } from '../../utils/date';
import { numeroBr } from '../../utils/numeroDigitado';
import { CampoNumero } from '../Form/CampoNumero';

/** Tipos de manejo que usam produto químico com carência de bula (dias informados pelo usuário). */
const TIPOS_COM_CARENCIA_PRODUTO = ['Herbicida', 'Defensivo'];

/** Rótulo da tela → código gravado em pasto_manejos.tipo. */
export const TIPO_MANEJO_CODIGO: Record<string, string> = {
  Adubação: 'ADUBACAO',
  Calagem: 'CALAGEM',
  Roçada: 'ROCADA',
  Herbicida: 'HERBICIDA',
  Defensivo: 'DEFENSIVO',
  'Medição de altura': 'MEDICAO_ALTURA',
};

/** Número do campo de texto (aceita vírgula); undefined se vazio ou inválido. */
export function numeroDoCampo(v: unknown): number | undefined {
  const n = numeroBr(typeof v === 'number' ? v : String(v ?? ''));
  return Number.isFinite(n) ? n : undefined;
}

/**
 * Monta o payload de registrar_manejo_pasto. Quantidade informada vale mais que a dose; sem produto, produto,
 * depósito, dose e quantidade não vão. A data, o custo e a baixa de estoque são decididos no servidor.
 */
export function montarPayloadManejo(
  tenantId: string,
  f: {
    pasto_id: string;
    tipo_manejo: string;
    data_manejo: string;
    novo_status: string;
    carencia_dias: string;
    adubacao_dias: string;
    observacoes: string;
    produto_id: string;
    deposito_id: string;
    quantidade: string;
    dose_por_ha: string;
    area_tratada: string;
    maquina_id: string;
    horas_maquina: string;
    altura_cm: string;
  },
  chave?: string
): Record<string, unknown> {
  const tipo = TIPO_MANEJO_CODIGO[f.tipo_manejo] ?? 'OUTRO';
  const medicao = tipo === 'MEDICAO_ALTURA';
  const comProduto = !medicao && !!f.produto_id;
  return {
    tenant_id: tenantId,
    pasto_id: f.pasto_id,
    tipo,
    data_manejo: f.data_manejo,
    area_tratada_ha: medicao ? undefined : numeroDoCampo(f.area_tratada),
    produto_id: comProduto ? f.produto_id : undefined,
    deposito_id: comProduto ? f.deposito_id || undefined : undefined,
    quantidade: comProduto ? numeroDoCampo(f.quantidade) : undefined,
    dose_por_ha:
      comProduto && !numeroDoCampo(f.quantidade) ? numeroDoCampo(f.dose_por_ha) : undefined,
    maquina_id: !medicao && f.maquina_id ? f.maquina_id : undefined,
    horas_maquina: !medicao && f.maquina_id ? numeroDoCampo(f.horas_maquina) : undefined,
    carencia_dias: TIPOS_COM_CARENCIA_PRODUTO.includes(f.tipo_manejo)
      ? numeroDoCampo(f.carencia_dias)
      : f.tipo_manejo === 'Adubação'
        ? numeroDoCampo(f.adubacao_dias)
        : undefined,
    altura_cm: medicao ? numeroDoCampo(f.altura_cm) : undefined,
    novo_status: f.novo_status || undefined,
    observacoes: f.observacoes.trim() || undefined,
    chave,
  };
}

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

const todayIso = () => hojeBrasilia();

const emptyForm = (pastoId = '') => ({
  pasto_id: pastoId,
  tipo_manejo: 'Adubação',
  data_manejo: todayIso(),
  novo_status: '' as NovoStatus,
  carencia_dias: '',
  adubacao_dias: '',
  observacoes: '',
  produto_id: '',
  deposito_id: '',
  quantidade: '',
  dose_por_ha: '',
  area_tratada: '',
  maquina_id: '',
  horas_maquina: '',
  altura_cm: '',
});

export const PastureManejoForm: React.FC<PastureManejoFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialPastureId,
}) => {
  const { activeTenantId } = useTenant();
  const { applyFarmFilter, activeFarmId, isGlobalMode } = useFarmFilter();
  const { confirm } = useConfirm();
  const [loading, setLoading] = useState(false);
  const [pastures, setPastures] = useState<any[]>([]);
  const [produtos, setProdutos] = useState<any[]>([]);
  const [depositos, setDepositos] = useState<any[]>([]);
  const [maquinas, setMaquinas] = useState<any[]>([]);

  const [formData, setFormData] = useState(() => emptyForm(initialPastureId));

  const canFetch = !!activeTenantId && (!!activeFarmId || isGlobalMode);

  useEffect(() => {
    if (isOpen) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- formulário em branco a cada abertura
      setFormData(emptyForm(initialPastureId));
    }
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

  // Insumos do estoque (produto, depósito) e máquinas, para o manejo que baixa estoque e custa.
  const fetchInsumos = async () => {
    const [prod, dep, maq] = await Promise.all([
      lerTudo<any>(
        applyFarmFilter(
          supabase
            .from('produtos')
            .select('id, nome, unidade, unidade_medida')
            .eq('tenant_id', activeTenantId)
            .is('deleted_at', null)
            .order('nome')
            .order('id')
        )
      ),
      applyFarmFilter(
        supabase
          .from('depositos')
          .select('id, nome, fazenda_id')
          .eq('tenant_id', activeTenantId)
          .is('deleted_at', null)
          .order('nome')
      ),
      applyFarmFilter(
        supabase
          .from('maquinas')
          .select('id, nome')
          .eq('tenant_id', activeTenantId)
          .neq('status', 'inactive')
          .order('nome')
      ),
    ]);
    setProdutos(prod.data || []);
    setDepositos(dep.data || []);
    setMaquinas(maq.data || []);
  };

  useEffect(() => {
    if (isOpen && canFetch) {
      // eslint-disable-next-line react-hooks/set-state-in-effect -- carga inicial ao abrir o painel
      fetchPastures();
      fetchInsumos();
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
    const medicao = formData.tipo_manejo === 'Medição de altura';
    const comCarenciaProduto = TIPOS_COM_CARENCIA_PRODUTO.includes(formData.tipo_manejo);
    const carenciaDias = parseInt(String(formData.carencia_dias), 10);
    if (comCarenciaProduto && !(carenciaDias >= 1 && carenciaDias <= CARENCIA_PRODUTO_MAX_DIAS)) {
      toast.error(
        `Informe a carência do produto em dias, conforme a bula (1 a ${CARENCIA_PRODUTO_MAX_DIAS}).`
      );
      return;
    }
    if (medicao && !(numeroDoCampo(formData.altura_cm) ?? 0)) {
      toast.error('Informe a altura do capim em centímetros.');
      return;
    }
    if (!medicao && formData.produto_id) {
      if (!formData.deposito_id) {
        toast.error('Escolha o depósito de onde sai o produto.');
        return;
      }
      if (!numeroDoCampo(formData.quantidade) && !numeroDoCampo(formData.dose_por_ha)) {
        toast.error('Informe a quantidade do produto ou a dose por hectare.');
        return;
      }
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

      const rpc = await supabase.rpc('registrar_manejo_pasto', {
        p_payload: montarPayloadManejo(
          activeTenantId as string,
          formData,
          `manejo-${formData.pasto_id}-${Date.now()}`
        ),
      });
      if (rpc.error) {
        throw rpc.error;
      }
      const res = rpc.data as { success?: boolean; error?: string; custo_total?: number } | null;
      if (!res?.success) {
        toast.error(res?.error || 'Não foi possível registrar o manejo.');
        return;
      }
      if (res.custo_total && res.custo_total > 0) {
        toast(
          `Custo lançado no pasto: ${res.custo_total.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}`,
          { icon: '💰' }
        );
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
                { value: `Medição de altura`, label: `Medição de altura do capim` },
              ]}
            />
          </div>

          {TIPOS_COM_CARENCIA_PRODUTO.includes(formData.tipo_manejo) && (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <Lock size={14} /> Carência do produto (dias){' '}
                <span style={{ color: 'var(--danger, #ef4444)' }}>*</span>
              </label>
              <CampoNumero
                casas={0}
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

          {formData.tipo_manejo === 'Adubação' && (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <Lock size={14} /> Aguardar quantos dias para o gado entrar (opcional)
              </label>
              <CampoNumero
                casas={0}
                min={0}
                max={180}
                className="tauze-input"
                placeholder="Vazio = padrão da empresa (Configurações > Bovinocultura)"
                value={formData.adubacao_dias}
                onChange={(e) => setFormData({ ...formData, adubacao_dias: e.target.value })}
              />
              <p style={{ margin: '6px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                Vale para esta adubação: o pasto só recebe animais depois desse prazo. Em
                rotacionado, 0 a 3 dias costuma bastar.
              </p>
            </div>
          )}

          {formData.tipo_manejo === 'Medição de altura' ? (
            <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
              <label className="tauze-label">
                <Ruler size={14} /> Altura do capim (cm){' '}
                <span style={{ color: 'var(--danger, #ef4444)' }}>*</span>
              </label>
              <CampoNumero
                min={1}
                className="tauze-input"
                value={formData.altura_cm}
                onChange={(e) => setFormData({ ...formData, altura_cm: e.target.value })}
              />
            </div>
          ) : (
            <>
              <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                <label className="tauze-label">
                  <Package size={14} /> Produto do estoque (opcional)
                </label>
                <SearchableSelect
                  value={formData.produto_id}
                  onChange={(val: any) => setFormData({ ...formData, produto_id: val })}
                  options={[
                    { value: '', label: 'Sem produto (só registrar)' },
                    ...produtos.map((pr) => ({
                      value: String(pr.id),
                      label: `${pr.nome} (${pr.unidade_medida || pr.unidade || 'un'})`,
                    })),
                  ]}
                />
              </div>
              {formData.produto_id && (
                <>
                  <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                    <label className="tauze-label">Depósito de onde sai</label>
                    <SearchableSelect
                      value={formData.deposito_id}
                      onChange={(val: any) => setFormData({ ...formData, deposito_id: val })}
                      options={[
                        { value: '', label: 'Selecione o depósito...' },
                        ...depositos
                          .filter(
                            (d) =>
                              !selectedPasture?.fazenda_id ||
                              d.fazenda_id === selectedPasture.fazenda_id
                          )
                          .map((d) => ({ value: String(d.id), label: String(d.nome) })),
                      ]}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">Quantidade total</label>
                    <input
                      type="text"
                      inputMode="decimal"
                      className="tauze-input"
                      placeholder="Ex.: 2000"
                      value={formData.quantidade}
                      onChange={(e) => setFormData({ ...formData, quantidade: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">ou Dose por hectare</label>
                    <input
                      type="text"
                      inputMode="decimal"
                      className="tauze-input"
                      placeholder="Ex.: 100"
                      value={formData.dose_por_ha}
                      disabled={!!numeroDoCampo(formData.quantidade)}
                      onChange={(e) => setFormData({ ...formData, dose_por_ha: e.target.value })}
                    />
                  </div>
                </>
              )}
              <div className="tauze-field-group">
                <label className="tauze-label">
                  Área tratada (ha)
                  {selectedPasture?.area ? ` — pasto: ${quantia(selectedPasture.area)} ha` : ''}
                </label>
                <input
                  type="text"
                  inputMode="decimal"
                  className="tauze-input"
                  placeholder="Vazio = área inteira do pasto"
                  value={formData.area_tratada}
                  onChange={(e) => setFormData({ ...formData, area_tratada: e.target.value })}
                />
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label">Máquina (opcional)</label>
                <SearchableSelect
                  value={formData.maquina_id}
                  onChange={(val: any) => setFormData({ ...formData, maquina_id: val })}
                  options={[
                    { value: '', label: 'Nenhuma' },
                    ...maquinas.map((m) => ({ value: String(m.id), label: String(m.nome) })),
                  ]}
                />
              </div>
              {formData.maquina_id && (
                <div className="tauze-field-group">
                  <label className="tauze-label">Horas de máquina</label>
                  <input
                    type="text"
                    inputMode="decimal"
                    className="tauze-input"
                    value={formData.horas_maquina}
                    onChange={(e) => setFormData({ ...formData, horas_maquina: e.target.value })}
                  />
                </div>
              )}
              {formData.produto_id && (
                <p
                  style={{
                    gridColumn: 'span 2',
                    margin: 0,
                    fontSize: 11,
                    color: 'hsl(var(--text-muted))',
                  }}
                >
                  O custo sai do custo médio do produto na data do manejo e a quantidade baixa do
                  estoque do depósito.
                </p>
              )}
            </>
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
