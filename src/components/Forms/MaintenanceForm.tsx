import React, { useState, useEffect, useMemo } from 'react';
import { CampoMoeda, CampoNumero } from '../Form/CampoNumero';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  Wrench,
  Settings,
  Calendar,
  Users,
  DollarSign,
  Truck,
  Activity,
  FileText,
  Clock,
  Gauge,
  ChevronRight,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { SearchableSelect } from './SearchableSelect';
import toast from 'react-hot-toast';
import { getTodayStr, hojeBrasilia } from '../../utils/date';
import { novoId } from '../../pages/Fleet/utils/filaOffline';
import { ConsumptionCart, type ConsumptionItem } from './ConsumptionCart';
import {
  STATUS_OS,
  TIPOS_OS,
  infoStatusOS,
  medidorAtual,
  statusOS,
  tipoOS,
  unidadeMedidor,
} from '../../utils/manutencaoFrota';

interface MaintenanceFormProps {
  isOpen: boolean;
  onClose: () => void;
  /** devolve a promessa do salvamento; recusado, o formulário continua aberto com o que foi digitado */
  onSubmit: (data: any) => void | Promise<unknown>;
  initialData?: any;
  actionId?: number;
}

/** O que o servidor compara para saber se a OS mudou em outro aparelho enquanto estava aberta aqui. */
const CAMPOS_CONFERIDOS = [
  'maquina_id',
  'tipo',
  'descricao',
  'data_inicio',
  'responsavel',
  'status',
  'valor_medidor',
  'custo_pecas_externas',
  'custo_mao_obra',
];

// Data local (YYYY-MM-DD). Fora do componente para nao ser tratada como chamada impura no render.
const getLocalDateISO = () => hojeBrasilia();

export const MaintenanceForm: React.FC<MaintenanceFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeTenantId } = useTenant();
  const { applyFarmFilter } = useFarmFilter();

  const INITIAL_MAINTENANCE_FORM = {
    maquina_id: '',
    tipo: 'preventiva',
    descricao: '',
    data_inicio: getLocalDateISO(),
    custo_pecas: '0',
    custo_mao_obra: '0',
    responsavel: '',
    status: 'open',
    meter_value: '',
    novo_id: '',
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `maintenance_form_${activeTenantId}`,
    initialState: INITIAL_MAINTENANCE_FORM,
    isOpen,
    isEditMode: !!initialData,
    itensForaDoRascunho: true,
  });

  // Peças do almoxarifado aplicadas na OS. As já gravadas guardam aqui o que foi lançado
  // (produto, depósito, quantidade, custo real): se a linha não mudou, ela é só mantida; se
  // mudou, o servidor devolve a antiga ao estoque e baixa a nova.
  const [items, setItems] = useState<ConsumptionItem[]>([]);
  const [pecasGravadas, setPecasGravadas] = useState<
    Record<
      string,
      { produto_id: string; deposito_id: string; quantidade: number; custo_total: number }
    >
  >({});

  /** edição: as peças da OS já chegaram do servidor (antes disso salvar as apagaria) */
  const [pecasCarregadas, setPecasCarregadas] = useState(false);
  /** a OS como estava ao abrir: se mudou em outro aparelho, o servidor recusa em vez de desfazer */
  const [esperado, setEsperado] = useState<Record<string, unknown> | null>(null);

  const [machines, setMachines] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);

  const [activeEtapa, setActiveEtapa] = useState('contexto');

  useEffect(() => {
    if (!actionId) {
      return;
    }
    queueMicrotask(() => {
      setActiveEtapa('contexto');
      // cada abertura começa sem peças; na edição elas são carregadas logo abaixo
      setItems([]);
      setPecasGravadas({});
      setPecasCarregadas(false);
    });
  }, [actionId]);

  // Edição: carrega as peças já lançadas na OS.
  useEffect(() => {
    if (!isOpen || !initialData?.id) {
      return;
    }
    let ativo = true;
    (async () => {
      const { data, error } = await supabase
        .from('manutencao_frota_itens')
        .select(
          'id, produto_id, deposito_id, quantidade, custo_unitario, custo_total, produtos(nome, unidade)'
        )
        .eq('manutencao_id', initialData.id)
        .order('created_at');
      if (!ativo) {
        return;
      }
      if (error) {
        toast.error(
          'Não foi possível carregar as peças desta OS. Feche e abra de novo antes de salvar.'
        );
        return;
      }
      const gravadas: typeof pecasGravadas = {};
      const linhas: ConsumptionItem[] = (data || []).map((i: any) => {
        gravadas[i.id] = {
          produto_id: i.produto_id,
          deposito_id: i.deposito_id,
          quantidade: Number(i.quantidade),
          custo_total: Number(i.custo_total || 0),
        };
        return {
          id: i.id,
          produto_id: i.produto_id,
          nome: i.produtos?.nome || '',
          quantidade: Number(i.quantidade),
          unidade: i.produtos?.unidade || '',
          custo_medio: Number(i.custo_unitario || 0),
          deposito_id: i.deposito_id,
        };
      });
      setPecasGravadas(gravadas);
      setItems(linhas);
      setPecasCarregadas(true);
    })();
    return () => {
      ativo = false;
    };
  }, [isOpen, initialData?.id, actionId]);

  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    queueMicrotask(() => {
      setFormData({
        maquina_id: initialData.maquina_id || '',
        tipo: tipoOS(initialData.tipo),
        descricao: initialData.descricao || '',
        data_inicio: initialData.data_inicio || getLocalDateISO(),
        custo_pecas: initialData.custo_pecas?.toString() || '0',
        custo_mao_obra: initialData.custo_mao_obra?.toString() || '0',
        responsavel: initialData.responsavel || '',
        status: statusOS(initialData.status),
        meter_value: initialData.valor_medidor?.toString() || '',
        novo_id: '',
      });
      setEsperado(
        Object.fromEntries(
          CAMPOS_CONFERIDOS.filter((c) => initialData[c] !== undefined).map((c) => [
            c,
            initialData[c],
          ])
        )
      );
    });
  }, [initialData, isOpen, actionId]);

  useEffect(() => {
    if (formData.maquina_id) {
      const machine = machines.find((m) => String(m.id) === String(formData.maquina_id));
      if (machine && !initialData) {
        queueMicrotask(() => {
          setFormData((prev) => ({
            ...prev,
            // leitura atual da máquina, na unidade dela (horas ou km)
            meter_value: medidorAtual(machine) ? String(medidorAtual(machine)) : '',
          }));
        });
      }
    }
  }, [formData.maquina_id, machines]);

  const selectedMachine = useMemo(
    () =>
      formData.maquina_id
        ? machines.find((m) => String(m.id) === String(formData.maquina_id))
        : undefined,
    [formData.maquina_id, machines]
  );

  // Linha já gravada e sem alteração: mantém (e vale o custo real da saída).
  const pecaInalterada = (i: ConsumptionItem) => {
    const g = pecasGravadas[i.id];
    return (
      !!g &&
      g.produto_id === i.produto_id &&
      g.deposito_id === i.deposito_id &&
      g.quantidade === Number(i.quantidade)
    );
  };

  // Peças do estoque: custo real das já lançadas + estimativa (custo médio) das novas.
  const custoPecasEstoque = useMemo(
    () =>
      items
        .filter((i) => i.produto_id)
        .reduce(
          (acc, i) =>
            acc +
            (pecaInalterada(i)
              ? pecasGravadas[i.id].custo_total
              : (Number(i.quantidade) || 0) * (Number(i.custo_medio) || 0)),
          0
        ),
    // eslint-disable-next-line react-hooks/exhaustive-deps
    [items, pecasGravadas]
  );

  const totalCost = useMemo(
    () =>
      custoPecasEstoque +
      (parseFloat(formData.custo_pecas || '0') || 0) +
      (parseFloat(formData.custo_mao_obra || '0') || 0),
    [custoPecasEstoque, formData.custo_pecas, formData.custo_mao_obra]
  );

  const fetchData = async () => {
    // Fetch Machines
    const { data: mData } = await applyFarmFilter(
      supabase.from('maquinas').select('*').eq('tenant_id', activeTenantId)
    );
    if (mData) {
      const transformed = mData.map((m: any) => ({
        ...m,
        horimetro_atual: m.horimetro_atual || 0,
        unidade_medida: unidadeMedidor(m) === 'km' ? 'km' : 'horas',
      }));
      setMachines(transformed);
    }
  };

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        fetchData();
      });
    }
  }, [isOpen]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    // os campos "required" do painel não bloqueiam o envio: a conferência é aqui
    const faltas: string[] = [];
    if (!formData.maquina_id) {
      faltas.push('a máquina');
    }
    if (!formData.data_inicio) {
      faltas.push('a data de início');
    }
    if (!formData.descricao.trim()) {
      faltas.push('a descrição do problema ou serviço');
    }
    if (faltas.length > 0) {
      toast.error(`Para salvar a ordem de serviço, informe ${faltas.join(', ')}.`);
      setActiveEtapa(!formData.maquina_id || !formData.data_inicio ? 'contexto' : 'descricao');
      return;
    }
    if (formData.data_inicio > getLocalDateISO()) {
      toast.error(
        'A data de início não pode estar no futuro. Para programar, deixe a OS como Aberta.'
      );
      setActiveEtapa('contexto');
      return;
    }
    const leitura = formData.meter_value === '' ? null : Number(formData.meter_value);
    if (leitura !== null && (!Number.isFinite(leitura) || leitura < 0)) {
      toast.error('A leitura do medidor é inválida.');
      setActiveEtapa('contexto');
      return;
    }
    // o banco exige a leitura ao concluir preventiva (é dela que sai a próxima revisão)
    if (
      formData.status === 'completed' &&
      tipoOS(formData.tipo) === 'preventiva' &&
      leitura === null
    ) {
      toast.error('Para concluir uma preventiva, informe o horímetro ou hodômetro da máquina.');
      setActiveEtapa('contexto');
      return;
    }
    if (
      (parseFloat(formData.custo_pecas) || 0) < 0 ||
      (parseFloat(formData.custo_mao_obra) || 0) < 0
    ) {
      toast.error('Os custos não podem ser negativos.');
      setActiveEtapa('custos');
      return;
    }
    // peças: linha com produto precisa de depósito e quantidade
    const pecas = items.filter((i) => i.produto_id);
    if (pecas.some((i) => !i.deposito_id)) {
      toast.error('Informe o depósito (almoxarifado) de onde sai cada peça.');
      setActiveEtapa('custos');
      return;
    }
    if (pecas.some((i) => !(Number(i.quantidade) > 0))) {
      toast.error('Informe a quantidade de cada peça (maior que zero).');
      setActiveEtapa('custos');
      return;
    }
    // já gravada e igual → só o id (fica como está); nova ou alterada → sai do estoque agora
    const itens = pecas.map((i) =>
      pecaInalterada(i)
        ? { id: i.id }
        : { produto_id: i.produto_id, deposito_id: i.deposito_id, quantidade: Number(i.quantidade) }
    );
    if (initialData && !pecasCarregadas) {
      toast.error('As peças desta OS ainda não carregaram. Aguarde, ou feche e abra de novo.');
      return;
    }
    // o id nasce com a OS e fica no rascunho: toque duplo ou nova tentativa não abre duas
    const novo_id = formData.novo_id || novoId();
    if (!initialData) {
      setFormData((f) => ({ ...f, novo_id }));
    }
    setLoading(true);
    try {
      await onSubmit({
        ...formData,
        itens,
        ...(initialData ? { esperado, itens_conhecidos: Object.keys(pecasGravadas) } : { novo_id }),
      });
      clearDraft();
    } catch {
      // a página já mostrou o motivo
    } finally {
      setLoading(false);
    }
  };

  const isContextoDone = !!formData.maquina_id && !!formData.tipo && !!formData.data_inicio;
  const isDescricaoDone = !!formData.status && !!formData.descricao;
  const isCustosDone = true; // Materiais e custos são opcionais

  const ETAPAS_CONFIG = [
    { id: 'contexto', label: '1. Contexto & Ativo', icon: Truck, color: '#3b82f6' },
    { id: 'descricao', label: '2. Diagnóstico & Status', icon: Activity, color: '#f59e0b' },
    { id: 'custos', label: '3. Peças & Custos', icon: DollarSign, color: '#10b981' },
  ];

  return (
    <SidePanel
      size="xlarge"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Ordem de Serviço' : 'Nova Ordem de Serviço'}
      subtitle={
        initialData
          ? 'Atualize os dados da manutenção realizada.'
          : 'Registre uma manutenção em um ativo da frota.'
      }
      icon={Wrench}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Ordem'}
    >
      <div style={{ display: 'flex', gap: '24px' }}>
        {/* Left Sidebar - Phase Navigation */}
        <div
          style={{
            width: '220px',
            flexShrink: 0,
            display: 'flex',
            flexDirection: 'column',
            gap: '8px',
          }}
        >
          {ETAPAS_CONFIG.map((et) => {
            let isCompleted = false;
            if (et.id === 'contexto') {
              isCompleted = isContextoDone;
            }
            if (et.id === 'descricao') {
              isCompleted = isDescricaoDone;
            }
            if (et.id === 'custos') {
              isCompleted = isCustosDone;
            }

            const isActive = activeEtapa === et.id;
            const Icon = et.icon;

            return (
              <button
                key={et.id}
                type="button"
                onClick={() => setActiveEtapa(et.id)}
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                  padding: '12px',
                  borderRadius: '12px',
                  border: 'none',
                  background: isActive ? `${et.color}15` : 'transparent',
                  color: isActive ? et.color : 'hsl(var(--text-secondary))',
                  cursor: 'pointer',
                  textAlign: 'left',
                  fontWeight: isActive ? 700 : 500,
                  transition: 'all 0.2s',
                  boxShadow: isActive ? `inset 3px 0 0 ${et.color}` : 'none',
                }}
              >
                <div
                  style={{
                    width: '32px',
                    height: '32px',
                    borderRadius: '8px',
                    background: isCompleted
                      ? et.color
                      : isActive
                        ? `${et.color}30`
                        : 'hsl(var(--bg-main))',
                    color: isCompleted ? '#fff' : isActive ? et.color : 'hsl(var(--text-muted))',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                  }}
                >
                  <Icon size={16} />
                </div>
                <span style={{ fontSize: '13px', flex: 1 }}>{et.label}</span>
                {isActive && <ChevronRight size={16} opacity={0.5} />}
              </button>
            );
          })}
        </div>

        {/* Right Content - Form Fields */}
        <div
          style={{
            flex: 1,
            minWidth: 0,
            background: 'hsl(var(--bg-card))',
            border: '1px solid hsl(var(--border))',
            borderRadius: '16px',
            padding: '24px',
          }}
        >
          {/* OS Dashboard Banner - FIXO NO TOPO */}
          <div
            style={{
              marginBottom: '24px',
              padding: '16px',
              background: 'rgba(59, 130, 246, 0.05)',
              border: '1px solid rgba(59, 130, 246, 0.2)',
              borderRadius: '12px',
              display: 'flex',
              justifyContent: 'space-between',
              alignItems: 'center',
            }}
          >
            <div>
              <span
                style={{
                  display: 'block',
                  fontSize: '11px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-muted))',
                  textTransform: 'uppercase',
                  marginBottom: '4px',
                }}
              >
                Custo da OS {custoPecasEstoque > 0 ? '(estoque + fora + mão de obra)' : ''}
              </span>
              <span style={{ fontSize: '24px', fontWeight: 900, color: '#3b82f6' }}>
                {totalCost.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
              </span>
            </div>
            <div style={{ textAlign: 'right' }}>
              <span
                style={{
                  display: 'block',
                  fontSize: '11px',
                  fontWeight: 700,
                  color: 'hsl(var(--text-muted))',
                  textTransform: 'uppercase',
                  marginBottom: '4px',
                }}
              >
                Status Atual
              </span>
              <span
                style={{
                  fontSize: '14px',
                  fontWeight: 800,
                  color: infoStatusOS(formData.status).cor,
                  padding: '4px 12px',
                  borderRadius: '20px',
                  background: infoStatusOS(formData.status).fundo,
                }}
              >
                {infoStatusOS(formData.status).rotulo}
              </span>
            </div>
          </div>

          <div
            style={{
              marginBottom: '24px',
              paddingBottom: '16px',
              borderBottom: '1px solid hsl(var(--border))',
            }}
          >
            <h3
              style={{
                margin: '0 0 4px 0',
                fontSize: '18px',
                display: 'flex',
                alignItems: 'center',
                gap: '8px',
              }}
            >
              {ETAPAS_CONFIG.find((e) => e.id === activeEtapa)?.label}
            </h3>
            <p style={{ margin: 0, fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
              {activeEtapa === 'contexto' && 'Identifique a máquina e defina o tipo de manutenção.'}
              {activeEtapa === 'descricao' &&
                'Defina o status e detalhe os serviços que serão realizados.'}
              {activeEtapa === 'custos' &&
                'Lance as peças do almoxarifado e informe o que foi comprado fora e a mão de obra.'}
            </p>
          </div>

          {activeEtapa === 'contexto' && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Truck size={14} /> Selecionar Máquina
                  </label>
                  <SearchableSelect
                    value={formData.maquina_id}
                    onChange={(val: any) => setFormData({ ...formData, maquina_id: val })}
                    options={[
                      { value: '', label: 'Selecione um ativo...' },
                      // máquina baixada não recebe OS nova (a que já tem a OS continua na lista)
                      ...(machines || [])
                        .filter(
                          (m) => m.status !== 'inactive' || String(m.id) === formData.maquina_id
                        )
                        .map((m) => ({
                          value: String(m.id),
                          label: String(m.nome),
                        })),
                    ]}
                  />
                  {selectedMachine?.garantia_ate &&
                    String(selectedMachine.garantia_ate) >= getTodayStr() && (
                      <div
                        role="status"
                        style={{ fontSize: 12, marginTop: 4, color: '#b45309', fontWeight: 600 }}
                      >
                        Peça em garantia até{' '}
                        {String(selectedMachine.garantia_ate).split('-').reverse().join('/')}
                        {selectedMachine.garantia_obs ? ` (${selectedMachine.garantia_obs})` : ''}.
                        Consulte a garantia antes de pagar o reparo.
                      </div>
                    )}
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Settings size={14} /> Tipo de Manutenção
                  </label>
                  <SearchableSelect
                    value={formData.tipo}
                    onChange={(val: any) => setFormData({ ...formData, tipo: val })}
                    options={TIPOS_OS.map((t) => ({ value: t.id, label: t.rotulo }))}
                  />
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    {selectedMachine?.unidade_medida === 'km' ? (
                      <>
                        <Gauge size={14} /> Hodômetro na Parada (km)
                      </>
                    ) : (
                      <>
                        <Clock size={14} /> Horímetro na Parada (h)
                      </>
                    )}
                  </label>
                  <CampoNumero
                    className="tauze-input"
                    casas={1}
                    placeholder="Ex: 4.520"
                    min="0"
                    value={formData.meter_value}
                    onChange={(e) => setFormData({ ...formData, meter_value: e.target.value })}
                    required
                  />
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Calendar size={14} /> Data de Início
                  </label>
                  <input
                    className="tauze-input"
                    type="date"
                    value={formData.data_inicio}
                    onChange={(e) => setFormData({ ...formData, data_inicio: e.target.value })}
                    required
                  />
                </div>

                <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                  <label className="tauze-label">
                    <Users size={14} /> Responsável / Oficina
                  </label>
                  <input
                    className="tauze-input"
                    type="text"
                    placeholder="Ex: Mecânica Silva, João..."
                    value={formData.responsavel}
                    onChange={(e) => setFormData({ ...formData, responsavel: e.target.value })}
                    required
                  />
                </div>
              </div>
            </div>
          )}

          {activeEtapa === 'descricao' && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Activity size={14} /> Status da Ordem
                  </label>
                  <SearchableSelect
                    value={formData.status}
                    onChange={(val: any) => setFormData({ ...formData, status: val })}
                    options={STATUS_OS.map((s) => ({ value: s.id, label: s.rotulo }))}
                  />
                  <div
                    className="tauze-field-hint"
                    style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', marginTop: '6px' }}
                  >
                    A máquina fica &quot;em manutenção&quot; enquanto a OS estiver na oficina ou
                    aguardando peças. OS apenas aberta não para a máquina.
                  </div>
                </div>
              </div>
              <div className="tauze-input-grid grid-col-1" style={{ marginTop: '16px' }}>
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <FileText size={14} /> Descrição do Problema / Serviço
                  </label>
                  <textarea
                    className="tauze-input tauze-textarea"
                    placeholder="Detalhe o que será realizado..."
                    value={formData.descricao}
                    onChange={(e) => setFormData({ ...formData, descricao: e.target.value })}
                    rows={6}
                    required
                  />
                </div>
              </div>
            </div>
          )}

          {activeEtapa === 'custos' && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <ConsumptionCart
                items={items}
                onChange={setItems}
                mode="consumption"
                filterModule="frota_manutencao"
                title="Peças do almoxarifado"
                subtitle={
                  formData.status === 'cancelled'
                    ? 'OS cancelada: ao salvar, as peças lançadas voltam ao estoque.'
                    : 'Ao salvar, cada peça sai do depósito escolhido. Remover a linha devolve a peça ao estoque.'
                }
              />

              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <DollarSign size={14} /> Peças e serviços de fora (R$)
                  </label>
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0,00"
                    min="0"
                    value={formData.custo_pecas}
                    onChange={(e) => setFormData({ ...formData, custo_pecas: e.target.value })}
                  />
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <DollarSign size={14} /> Mão de Obra (R$)
                  </label>
                  <CampoMoeda
                    className="tauze-input"
                    placeholder="0,00"
                    min="0"
                    value={formData.custo_mao_obra}
                    onChange={(e) => setFormData({ ...formData, custo_mao_obra: e.target.value })}
                  />
                </div>
              </div>
            </div>
          )}
        </div>
      </div>
    </SidePanel>
  );
};
