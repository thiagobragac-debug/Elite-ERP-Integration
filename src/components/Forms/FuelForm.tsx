import { quantia } from '../../utils/format';
import { lerTudo } from '../../utils/supabasePaging';
import React, { useState, useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';
import { ehImplemento } from '../../pages/Fleet/hooks/useFleetControls';

import {
  Fuel,
  Truck,
  Calendar,
  Droplets,
  Activity,
  User,
  Clock,
  AlertCircle,
  Gauge,
  CheckCircle2,
  ChevronRight,
  MapPin,
} from 'lucide-react';
import { CampoNumero } from '../../components/Form/CampoNumero';
import { SidePanel } from '../Layout/SidePanel';
import { SearchableSelect } from './SearchableSelect';
import { ConsumptionCart } from './ConsumptionCart';
import { supabase } from '../../lib/supabase';
import { listaComCache, chaveListaCampo } from '../../lib/listaComCache';
import { buscarHistoricoAbastecimento, chaveHistoricoAbastecimento } from '../../lib/saldoCampo';
import { AvisoDadosSalvos } from './AvisoDadosSalvos';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usePermissions } from '../../hooks/usePermissions';
import { medidorAtual, unidadeMedidor } from '../../utils/manutencaoFrota';
import {
  classePillConsumo,
  descreverConsumo,
  previaConsumo,
  ROTULO_STATUS_CONSUMO,
  type LancamentoConsumo,
} from '../../pages/Fleet/utils/consumo';
import { ContaPagarCampos, contaPagarInicial, type DadosContaPagar } from './ContaPagarCampos';
import { novoId } from '../../pages/Fleet/utils/filaOffline';
import { avisoCNH } from '../../pages/Fleet/hooks/useOperators';
import toast from 'react-hot-toast';
import { hojeBrasilia } from '../../utils/date';

interface FuelFormProps {
  isOpen: boolean;
  onClose: () => void;
  /** devolve a promessa do salvamento; recusado, o formulário continua aberto com o que foi digitado */
  onSubmit: (data: any) => void | Promise<unknown>;
  initialData?: any;
  actionId?: number;
}

// Data local (YYYY-MM-DD). Fora do componente para nao ser tratada como chamada impura no render.
const getLocalDateISO = () => hojeBrasilia();

export const FuelForm: React.FC<FuelFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeTenantId } = useTenant();
  const { applyFarmFilter, activeFarmId } = useFarmFilter();
  const { can } = usePermissions();
  // pagar na hora mexe no saldo da conta, e não lançar deixa a despesa fora: só quem lança no Financeiro
  const podeFinanceiro = can('financeiro', 'write');

  const INITIAL_FUEL_FORM = {
    machine_id: '',
    date: getLocalDateISO(),
    meter_value: '',
    responsible: '',
    is_interno: true,
    fornecedor_id: '',
    numero_recibo: '',
    tanque_cheio: false,
    // posto: pago na hora, a prazo ou fora do Financeiro (PCT-16)
    pagamento_posto: 'VISTA' as 'VISTA' | 'PRAZO' | 'NAO_LANCAR',
    novo_id: '',
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `fuel_form_${activeTenantId}`,
    initialState: INITIAL_FUEL_FORM,
    isOpen,
    isEditMode: !!initialData,
    itensForaDoRascunho: true,
  });

  const [activeEtapa, setActiveEtapa] = useState('contexto');
  const [contaPagar, setContaPagar] = useState<DadosContaPagar>(contaPagarInicial());

  const [items, setItems] = useState<any[]>([]);
  const [machines, setMachines] = useState<any[]>([]);
  const [locations, setLocations] = useState<any[]>([]);
  const [profiles, setProfiles] = useState<any[]>([]);
  const [operadores, setOperadores] = useState<any[]>([]);
  const [fornecedores, setFornecedores] = useState<any[]>([]);
  const [lastMeterValueRaw, setLastMeterValue] = useState<number | null>(null);
  const [historicoConsumo, setHistoricoConsumo] = useState<LancamentoConsumo[]>([]);
  const [avisoListas, setAvisoListas] = useState<string | null>(null);
  const [avisoMedidor, setAvisoMedidor] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  // O formulário fica montado: os itens do lançamento anterior não podem voltar num novo.
  useEffect(() => {
    if (!isOpen || initialData) {
      return;
    }
    queueMicrotask(() => {
      setItems([]);
      setActiveEtapa('contexto');
      setContaPagar(contaPagarInicial());
    });
  }, [isOpen, initialData, actionId]);

  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    queueMicrotask(() => {
      setActiveEtapa('contexto');
      setFormData({
        novo_id: '',
        machine_id: initialData.maquina_id || '',
        date: initialData.data || getLocalDateISO(),
        meter_value: initialData.valor_medidor?.toString() || '',
        responsible: initialData.responsavel || '',
        is_interno: initialData.is_interno ?? true,
        fornecedor_id: initialData.fornecedor_id || '',
        numero_recibo: initialData.numero_recibo || '',
        tanque_cheio: initialData.tanque_cheio ?? false,
        pagamento_posto: initialData.conta_pagar_id ? 'PRAZO' : 'NAO_LANCAR',
      });
    });
  }, [initialData, isOpen, actionId]);

  const fetchData = async () => {
    // guarda a data da cópia mais antiga usada, para o aviso "dados de dd/mm hh:mm"
    let maisAntigo: string | null = null;
    const lista = async (
      chave: string,
      buscar: () => PromiseLike<{ data: any[] | null; error?: unknown }>
    ) => {
      const r = await listaComCache<any>(chave, buscar);
      if (r.doCache && r.salvoEm && (!maisAntigo || r.salvoEm < maisAntigo)) {
        maisAntigo = r.salvoEm;
      }
      return r;
    };
    // Máquinas que podem ser abastecidas: tudo menos as baixadas (máquina na oficina também
    // recebe combustível para teste e deslocamento).
    // PCT-36 (FRO-20): todas as máquinas do cliente (a do grupo abastece na bomba de outra
    // fazenda); as da fazenda ativa vêm primeiro.
    // Modo campo (UX-03): cada lista é guardada no aparelho e serve de reserva quando falta sinal
    const { data: mDataTodas } = await lista(
      chaveListaCampo('abastecimento_maquinas', activeTenantId),
      () =>
        supabase
          .from('maquinas')
          .select('*')
          .eq('tenant_id', activeTenantId)
          .neq('status', 'inactive')
    );
    const mData = mDataTodas
      ? [...mDataTodas].sort(
          (a: any, b: any) =>
            Number(b.fazenda_id === activeFarmId) - Number(a.fazenda_id === activeFarmId) ||
            String(a.nome).localeCompare(String(b.nome))
        )
      : mDataTodas;
    if (mData) {
      const transformed = mData.map((m: any) => ({
        ...m,
        // a unidade vem do tipo de medidor da máquina; "horimetro_atual" aqui é a leitura
        // atual na unidade dela (horas ou km), que é o que o formulário compara
        unidade_medida: unidadeMedidor(m) === 'km' ? 'km' : 'horas',
        horimetro_atual: medidorAtual(m),
        capacidade_tanque: m.capacidade_tanque || 0,
        consumo_estimado: m.consumo_estimado || 0,
      }));
      setMachines(transformed);
    }

    // Fetch Inventory Locations (Tanks), active and type Tanque
    const { data: lData } = await lista(
      chaveListaCampo('abastecimento_tanques', activeTenantId, activeFarmId),
      () =>
        applyFarmFilter(
          supabase.from('depositos').select('id, nome').eq('tenant_id', activeTenantId)
        )
          .eq('status', 'ativo')
          .is('deleted_at', null)
          .eq('tipo', 'Tanque')
    );
    if (lData) {
      setLocations(lData);
    }

    // Operadores cadastrados na Frota (tratoristas e motoristas, com a validade da CNH)
    const { data: opData } = await lista(
      chaveListaCampo('abastecimento_operadores', activeTenantId),
      () =>
        supabase
          .from('vw_frota_operadores')
          .select('id, nome, situacao_cnh, dias_cnh')
          .eq('tenant_id', activeTenantId)
          .eq('ativo', true)
          .order('nome')
    );
    if (opData) {
      setOperadores(opData);
    }

    // Fetch Profiles
    const { data: profData } = await lista(
      chaveListaCampo('abastecimento_usuarios', activeTenantId),
      () => supabase.from('profiles').select('id, full_name').eq('tenant_id', activeTenantId)
    );
    if (profData) {
      setProfiles(profData);
    }

    // Fetch Fornecedores
    const { data: fornData } = await lista(
      chaveListaCampo('abastecimento_fornecedores', activeTenantId),
      () =>
        lerTudo<any>(
          supabase
            .from('parceiros')
            .select('id, nome, fantasia, contato')
            .eq('tenant_id', activeTenantId)
            .eq('is_supplier', true)
            .order('nome')
            .order('id')
        )
    );
    if (fornData) {
      setFornecedores(fornData);
    }
    setAvisoListas(maisAntigo);
  };

  useEffect(() => {
    if (isOpen) {
      queueMicrotask(() => {
        fetchData();
      });
    }
  }, [isOpen]);

  const lastMeterValue = formData.machine_id ? lastMeterValueRaw : null;
  const pagamentoPosto = podeFinanceiro ? formData.pagamento_posto || 'VISTA' : 'PRAZO';

  // Histórico da máquina: serve à prévia de consumo (mesma regra da tela de Abastecimentos) e à
  // última leitura do medidor (1ª linha). Sem sinal, usa a cópia guardada e avisa a data (UX-03).
  useEffect(() => {
    if (!formData.machine_id || !activeTenantId) {
      return;
    }
    let ativo = true;
    const maquinaId = formData.machine_id;
    listaComCache<any>(chaveHistoricoAbastecimento(activeTenantId, maquinaId), () =>
      buscarHistoricoAbastecimento(maquinaId)
    ).then(({ data, doCache, salvoEm }) => {
      if (!ativo) {
        return;
      }
      const linhas = (data as LancamentoConsumo[]) || [];
      setHistoricoConsumo(linhas);
      setAvisoMedidor(doCache && salvoEm ? salvoEm : null);
      if (linhas.length > 0) {
        setLastMeterValue(linhas[0].valor_medidor as any);
      } else {
        const machine = machines.find((m) => m.id === maquinaId);
        setLastMeterValue(machine?.horimetro_atual || 0);
      }
    });
    return () => {
      ativo = false;
    };
  }, [formData.machine_id, machines, activeTenantId]);

  const selectedMachine = React.useMemo(
    () => (formData.machine_id ? machines.find((m) => m.id === formData.machine_id) : undefined),
    [formData.machine_id, machines]
  );

  // Prévia do consumo deste abastecimento: tanque cheio a tanque cheio, com os parciais do intervalo
  const previa = React.useMemo(() => {
    const totalLiters = items.reduce((acc, item) => acc + (parseFloat(item.quantidade) || 0), 0);
    if (!selectedMachine || !formData.meter_value || totalLiters <= 0) {
      return null;
    }
    return previaConsumo(
      historicoConsumo,
      {
        id: initialData?.id ?? null,
        data: formData.date,
        valor_medidor: formData.meter_value,
        litros: totalLiters,
        tanque_cheio: !!formData.tanque_cheio,
        created_at: new Date().toISOString(),
      },
      selectedMachine
    );
  }, [
    selectedMachine,
    formData.meter_value,
    formData.date,
    formData.tanque_cheio,
    items,
    historicoConsumo,
    initialData,
  ]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    const litrosTotais = items.reduce((acc, i) => acc + (parseFloat(i.quantidade) || 0), 0);
    const capacidade = Number(selectedMachine?.capacidade_tanque) || 0;
    if (capacidade > 0 && litrosTotais > capacidade) {
      toast.error(
        `O abastecimento (${quantia(litrosTotais)} L) passa da capacidade do tanque (${quantia(capacidade)} L). Confira os litros.`
      );
      return;
    }
    // o id nasce com o lançamento e fica no rascunho: salvar de novo depois de uma queda não repete
    const novo_id = formData.novo_id || novoId();
    setFormData((f) => ({ ...f, novo_id }));
    setLoading(true);
    try {
      await onSubmit({
        ...formData,
        novo_id,
        items,
        // só abastecimento novo e em posto gera conta a pagar (a prazo ou já paga)
        conta_pagar:
          initialData || formData.is_interno || pagamentoPosto === 'NAO_LANCAR'
            ? null
            : pagamentoPosto === 'VISTA'
              ? {
                  a_vista: true,
                  conta_bancaria_id: contaPagar.contaBancariaId || null,
                  metodo: contaPagar.metodo,
                }
              : { vencimento: contaPagar.vencimento, metodo: contaPagar.metodo },
      });
      clearDraft();
    } catch {
      // a página já mostrou o motivo
    } finally {
      setLoading(false);
    }
  };

  const ETAPAS_CONFIG = [
    { id: 'contexto', label: '1. Dados Gerais', icon: Truck, color: '#3b82f6' },
    { id: 'combustivel', label: '2. Combustível & Análise', icon: Droplets, color: '#f59e0b' },
  ];

  const isContextoDone =
    !!formData.machine_id && !!formData.meter_value && !!formData.date && !!formData.responsible;
  const isCombustivelDone = items.length > 0 && items.some((i) => i.produto_id);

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
      title={initialData ? 'Editar Abastecimento' : 'Novo Registro de Abastecimento'}
      subtitle="Controle o consumo de combustível da sua frota."
      icon={Fuel}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Registro'}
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
            if (et.id === 'combustivel') {
              isCompleted = isCombustivelDone;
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
                  {isCompleted ? <CheckCircle2 size={16} /> : <Icon size={16} />}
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
              {activeEtapa === 'contexto' &&
                'Defina os dados da máquina, data e posto de abastecimento.'}
              {activeEtapa === 'combustivel' && 'Lance os insumos consumidos.'}
            </p>
          </div>

          {activeEtapa === 'contexto' && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <AvisoDadosSalvos
                salvoEm={avisoListas ?? avisoMedidor}
                detalhe="A última leitura do medidor pode estar desatualizada: confira no painel da máquina antes de lançar."
              />
              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                  <label
                    className="tauze-label"
                    style={{
                      marginBottom: '8px',
                      display: 'flex',
                      alignItems: 'center',
                      gap: '4px',
                    }}
                  >
                    <MapPin size={14} /> Origem do Abastecimento
                  </label>
                  <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '16px' }}>
                    <button
                      type="button"
                      onClick={() => setFormData({ ...formData, is_interno: true })}
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        gap: '8px',
                        padding: '12px',
                        borderRadius: '8px',
                        border: formData.is_interno
                          ? '2px solid #3b82f6'
                          : '1px solid hsl(var(--border))',
                        background: formData.is_interno
                          ? 'rgba(59, 130, 246, 0.1)'
                          : 'hsl(var(--bg-card))',
                        color: formData.is_interno ? '#3b82f6' : 'hsl(var(--text-secondary))',
                        fontWeight: 600,
                        cursor: 'pointer',
                        transition: 'all 0.2s',
                      }}
                    >
                      <Droplets size={18} /> Bomba Interna (Estoque)
                    </button>
                    <button
                      type="button"
                      onClick={() => setFormData({ ...formData, is_interno: false })}
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        gap: '8px',
                        padding: '12px',
                        borderRadius: '8px',
                        border: !formData.is_interno
                          ? '2px solid #f59e0b'
                          : '1px solid hsl(var(--border))',
                        background: !formData.is_interno
                          ? 'rgba(245, 158, 11, 0.1)'
                          : 'hsl(var(--bg-card))',
                        color: !formData.is_interno ? '#f59e0b' : 'hsl(var(--text-secondary))',
                        fontWeight: 600,
                        cursor: 'pointer',
                        transition: 'all 0.2s',
                      }}
                    >
                      <Fuel size={18} /> Posto Terceirizado
                    </button>
                  </div>
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Truck size={14} /> Máquina / Veículo
                  </label>
                  <SearchableSelect
                    disabled={!!initialData}
                    value={formData.machine_id}
                    onChange={(val: any) => setFormData({ ...formData, machine_id: val })}
                    placeholder="Selecione a máquina..."
                    options={machines
                      .filter((m) => !ehImplemento(m))
                      .map((m) => ({ value: m.id, label: m.nome }))}
                  />
                  {selectedMachine?.status === 'broken' && (
                    <div className="tauze-field-hint" role="alert" style={{ color: '#b91c1c' }}>
                      Atenção: esta máquina está marcada como Quebrada/bloqueada (checklist
                      reprovado ou avaria). Confira antes de abastecer.
                    </div>
                  )}
                  {selectedMachine && (
                    <div
                      className="tauze-field-hint"
                      style={{
                        color: 'hsl(var(--brand))',
                        fontSize: '11px',
                        fontWeight: 600,
                        marginTop: '6px',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '4px',
                      }}
                    >
                      <Activity size={12} /> Último Reg:{' '}
                      {lastMeterValue ?? selectedMachine.horimetro_atual}
                      {selectedMachine.unidade_medida === 'horas' ? 'h' : 'km'} | Cap. Tanque:{' '}
                      {quantia(selectedMachine.capacidade_tanque)}L
                    </div>
                  )}
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    {selectedMachine?.unidade_medida === 'km' ? (
                      <>
                        <Gauge size={14} /> Hodômetro Atual (km)
                      </>
                    ) : (
                      <>
                        <Clock size={14} /> Horímetro Atual (h)
                      </>
                    )}
                  </label>
                  <CampoNumero
                    casas={1}
                    className="tauze-input"
                    placeholder="Ex: 4520"
                    value={formData.meter_value}
                    onChange={(e) => setFormData({ ...formData, meter_value: e.target.value })}
                    required
                  />
                  {selectedMachine &&
                    lastMeterValue !== null &&
                    Number(formData.meter_value) < lastMeterValue &&
                    formData.meter_value !== '' && (
                      <div
                        className="tauze-field-error"
                        style={{
                          color: '#ef4444',
                          fontSize: '11px',
                          fontWeight: 600,
                          marginTop: '6px',
                          display: 'flex',
                          alignItems: 'center',
                          gap: '4px',
                        }}
                      >
                        <AlertCircle size={12} /> A leitura não pode ser menor que a última (
                        {lastMeterValue}).
                      </div>
                    )}
                </div>

                <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                  <label
                    className="tauze-checkbox-container"
                    style={{
                      display: 'flex',
                      alignItems: 'center',
                      gap: '8px',
                      cursor: 'pointer',
                      padding: '12px',
                      background: 'hsl(var(--bg-main))',
                      borderRadius: '8px',
                      border: '1px solid hsl(var(--border))',
                    }}
                  >
                    <input
                      type="checkbox"
                      checked={formData.tanque_cheio}
                      onChange={(e) => setFormData({ ...formData, tanque_cheio: e.target.checked })}
                      style={{ width: '18px', height: '18px', accentColor: 'hsl(var(--brand))' }}
                    />
                    <div style={{ display: 'flex', flexDirection: 'column' }}>
                      <span style={{ fontWeight: 600, fontSize: '14px' }}>
                        Completou o Tanque? (Tanque Cheio)
                      </span>
                      <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                        Marque se o abastecimento encheu a capacidade total do veículo. Isso é
                        crucial para o cálculo exato de autonomia.
                      </span>
                    </div>
                  </label>
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Calendar size={14} /> Data
                  </label>
                  <input
                    className="tauze-input"
                    type="date"
                    value={formData.date}
                    disabled={!!initialData}
                    onChange={(e) => setFormData({ ...formData, date: e.target.value })}
                    required
                  />
                  {initialData && (
                    <div className="tauze-field-hint">
                      Para mudar a data ou a máquina, exclua o abastecimento e lance de novo.
                    </div>
                  )}
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <User size={14} /> Responsável / Operador
                  </label>
                  <SearchableSelect
                    value={formData.responsible}
                    onChange={(val: any) => {
                      setFormData({ ...formData, responsible: val });
                      const aviso = avisoCNH(operadores.find((o) => o.nome === val));
                      if (aviso) {
                        toast(aviso, { icon: '⚠️' });
                      }
                    }}
                    placeholder="Selecione o operador..."
                    // sem operador cadastrado, mantém a lista de usuários do sistema como antes
                    options={
                      operadores.length > 0
                        ? operadores.map((o) => ({ value: o.nome, label: o.nome }))
                        : profiles.map((p) => ({
                            value: p.full_name || p.id,
                            label: p.full_name || p.id,
                          }))
                    }
                  />
                </div>

                {!formData.is_interno && (
                  <>
                    <div className="tauze-field-group">
                      <label className="tauze-label">Fornecedor / Posto</label>
                      <SearchableSelect
                        value={formData.fornecedor_id}
                        onChange={(val: any) => setFormData({ ...formData, fornecedor_id: val })}
                        placeholder="Selecione o posto..."
                        options={fornecedores.map((f) => ({
                          value: f.id,
                          label: f.fantasia || f.nome || f.contato || 'Sem nome',
                        }))}
                      />
                    </div>
                    <div className="tauze-field-group">
                      <label className="tauze-label">Nº Recibo / NF</label>
                      <input
                        className="tauze-input"
                        type="text"
                        placeholder="Opcional"
                        value={formData.numero_recibo}
                        onChange={(e) =>
                          setFormData({ ...formData, numero_recibo: e.target.value })
                        }
                      />
                    </div>
                    {!initialData && (
                      <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
                        {podeFinanceiro && (
                          <>
                            <label className="tauze-label">Como foi pago</label>
                            <SearchableSelect
                              value={pagamentoPosto}
                              onChange={(v: any) =>
                                setFormData({ ...formData, pagamento_posto: v })
                              }
                              options={[
                                {
                                  value: 'VISTA',
                                  label: 'Pago na hora (sai da conta ou do caixa)',
                                },
                                { value: 'PRAZO', label: 'A prazo (conta a pagar para o posto)' },
                                { value: 'NAO_LANCAR', label: 'Não lançar no Financeiro' },
                              ]}
                            />
                          </>
                        )}
                        <p
                          style={{
                            fontSize: '12px',
                            color: 'hsl(var(--text-muted))',
                            margin: '6px 0 12px',
                          }}
                        >
                          {pagamentoPosto === 'NAO_LANCAR'
                            ? 'O valor fica só no custo da máquina. O saldo da conta e o resultado da fazenda não mudam.'
                            : 'O valor entra no Financeiro como "Combustível", no centro de custo desta máquina, com a data do abastecimento.'}
                        </p>
                        {pagamentoPosto !== 'NAO_LANCAR' && (
                          <ContaPagarCampos
                            valor={{ ...contaPagar, aVista: pagamentoPosto === 'VISTA' }}
                            onChange={setContaPagar}
                            semFornecedor
                            semEscolhaPagamento
                          />
                        )}
                      </div>
                    )}
                  </>
                )}
              </div>
            </div>
          )}

          {activeEtapa === 'combustivel' && (
            <div
              className="animate-slide-up"
              style={{ display: 'flex', flexDirection: 'column', gap: '20px' }}
            >
              <ConsumptionCart
                items={items}
                onChange={setItems}
                mode="consumption"
                filterModule="frota_abastecimento"
                exemploCategoria="Combustíveis"
                hideDeposit={!formData.is_interno}
              />

              {/* Termômetro de Consumo */}
              {previa && (
                <div
                  style={{
                    marginTop: '24px',
                    padding: '16px',
                    borderRadius: '12px',
                    background: 'hsl(var(--bg-main))',
                    border: '1px solid hsl(var(--border))',
                  }}
                >
                  <h5
                    style={{
                      fontSize: '12px',
                      fontWeight: 700,
                      color: 'hsl(var(--text-muted))',
                      marginBottom: '8px',
                    }}
                  >
                    Consumo desde o último tanque cheio
                  </h5>
                  {previa.trecho ? (
                    <div
                      style={{
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'space-between',
                      }}
                    >
                      <div>
                        <span style={{ fontSize: '24px', fontWeight: 800 }}>
                          {previa.trecho.consumo.toLocaleString('pt-BR', {
                            minimumFractionDigits: 2,
                            maximumFractionDigits: 2,
                          })}
                        </span>
                        <span
                          style={{
                            fontSize: '14px',
                            color: 'hsl(var(--text-muted))',
                            marginLeft: '4px',
                          }}
                        >
                          {previa.unidade}
                        </span>
                      </div>
                      <span
                        className={`status-pill ${classePillConsumo(previa.trecho.status)}`}
                        title={descreverConsumo(
                          previa.trecho.consumo,
                          previa.trecho.referencia,
                          previa.trecho.desvio,
                          previa.unidade
                        )}
                      >
                        {ROTULO_STATUS_CONSUMO[previa.trecho.status]}
                      </span>
                    </div>
                  ) : (
                    <span style={{ fontSize: '13px', color: 'hsl(var(--text-muted))' }}>
                      {previa.motivo === 'SEM_CHEIO'
                        ? 'Marque "Tanque cheio" para medir o consumo: ele só vale de um tanque cheio até o próximo.'
                        : previa.motivo === 'SEM_LEITURA'
                          ? 'Informe a leitura do medidor para medir o consumo.'
                          : 'Ainda não há um tanque cheio anterior com leitura para comparar.'}
                    </span>
                  )}
                </div>
              )}
            </div>
          )}
        </div>
      </div>
    </SidePanel>
  );
};
