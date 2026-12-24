import React, { useState, useEffect, useMemo, useRef } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';
import { usePermissions } from '../../hooks/usePermissions';
import { z } from 'zod';
import toast from 'react-hot-toast';
import {
  Truck,
  Calendar,
  Layers,
  Settings,
  Hash,
  Activity,
  Tag,
  DollarSign,
  Gauge,
  Clock,
  FileText,
  Lock,
  MapPin,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { SearchableSelect } from './SearchableSelect';
import { showValidationAlert } from '../../utils/validationAlert';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { usaKm } from '../../utils/manutencaoFrota';
import { MachineMeterAndRelease } from '../../pages/Fleet/components/MachineMeterAndRelease';
import { MachineQrLabel } from '../../pages/Fleet/components/MachineQrLabel';
import { MachineCostBreakdown } from '../../pages/Fleet/components/MachineCostBreakdown';
import { MachineOccurrences } from '../../pages/Fleet/components/MachineOccurrences';
import { MachineLubricants } from '../../pages/Fleet/components/MachineLubricants';
import {
  padraoDepreciacao,
  sugerirCustoReferencia,
  textoDepreciacao,
  vidaAnosPadrao,
} from '../../pages/Fleet/utils/depreciacao';
import { CampoMoeda, CampoNumero } from '../Form/CampoNumero';
import { SectionBadge } from './SectionBadge';

// ─── Section Badge ───────────────────────────────────────────────────────────
// ─── Validation Schema ────────────────────────────────────────────────────────
const CLASSES_MAQUINA = [
  { value: 'TRATOR', label: 'Trator' },
  { value: 'COLHEDORA', label: 'Colhedora' },
  { value: 'MAQUINA_PESADA', label: 'Máquina pesada' },
  { value: 'IMPLEMENTO', label: 'Implemento (sem motor)' },
  { value: 'CAMINHAO', label: 'Caminhão' },
  { value: 'UTILITARIO', label: 'Utilitário / picape' },
  { value: 'MOTO', label: 'Moto' },
  { value: 'OUTRO', label: 'Outra (o sistema tenta deduzir pela categoria)' },
];

const getMachineSchema = (unidadeMedida: string, ehImplemento = false) => {
  const currentYear = new Date().getFullYear();
  return z.object({
    nome: z.string().min(1, 'O Nome do Ativo é obrigatório.'),
    marca: z.string().min(1, 'A Marca é obrigatória.'),
    modelo: z.string().min(1, 'O Modelo é obrigatório.'),
    categoria: z.string().min(1, 'A Categoria é obrigatória.'),
    unidade_id: z.string().min(1, 'Selecione a fazenda (centro de custo) da máquina.'),
    ano_fabricacao: z.coerce
      .number()
      .min(1950, 'Ano de fabricação irreal.')
      .max(currentYear + 1, 'Ano de fabricação não pode ser maior que o próximo ano.')
      .optional()
      .or(z.literal('')),
    ano_modelo: z.coerce
      .number()
      .min(1950, 'Ano do modelo irreal.')
      .max(currentYear + 2, 'Ano do modelo inválido.')
      .optional()
      .or(z.literal('')),
    horimetro_inicial:
      unidadeMedida === 'horas'
        ? z.coerce.number().min(0, 'O horímetro inicial não pode ser negativo.')
        : z.any().optional(),
    quilometragem_inicial:
      unidadeMedida === 'km'
        ? z.coerce.number().min(0, 'A quilometragem inicial não pode ser negativa.')
        : z.any().optional(),
    placa:
      unidadeMedida === 'km'
        ? z.string().min(7, 'Placa é obrigatória para veículos de rua.')
        : z.string().optional(),
    chassi:
      unidadeMedida === 'horas' && !ehImplemento
        ? z.string().min(3, 'Informe o chassi ou número de série (mín. 3 caracteres).')
        : z.string().optional(),
    status: z.enum(['active', 'maintenance', 'broken', 'inactive', 'reforming']),
    propriedade: z.string().min(1, 'A Propriedade é obrigatória.'),
  });
};

interface MachineFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
}

export const MachineForm: React.FC<MachineFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
}) => {
  const { activeTenantId } = useTenant();
  const { activeFarmId } = useFarmFilter();
  const { can } = usePermissions();

  const INITIAL_MACHINE_FORM = {
    nome: '',
    patrimonio: '',
    marca: '',
    modelo: '',
    categoria: '',
    horimetro_inicial: '0',
    quilometragem_inicial: '0',
    placa: '',
    ano_fabricacao: new Date().getFullYear().toString(),
    ano_modelo: new Date().getFullYear().toString(),
    status: 'active',
    chassi: '',
    combustivel: 'Diesel',
    capacidade_tanque: '',
    valor_compra: '',
    aluguel_mensal: '',
    garantia_ate: '',
    garantia_obs: '',
    taxa_juros_aa: '6',
    data_aquisicao: '',
    medidor_aquisicao: '',
    vida_util_uso: '',
    vida_util_anos: '',
    valor_residual_pct: '',
    potencia: '',
    peso_operacional: '',
    intervalo_revisao: '250',
    consumo_estimado: '',
    custo_hora_referencia: '',
    consumo_alerta_atencao_pct: '',
    consumo_alerta_alto_pct: '',
    data_proxima_revisao: '',
    observacoes: '',
    unidade_medida: 'horas',
    classe: 'OUTRO',
    propriedade: 'Próprio',
    telemetry_id: '',
    telemetry_provider: 'Nenhum',
    unidade_id: '',
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `machine_form_${activeTenantId}`,
    initialState: INITIAL_MACHINE_FORM,
    isOpen,
    isEditMode: !!initialData,
  });

  /** o cadastro como estava ao abrir a edição */
  const gravadoRef = useRef<Record<string, unknown> | null>(null);
  const [loading, setLoading] = useState(false);
  // FRO-24: com OS aberta a máquina não volta a Operacional pela edição do cadastro.
  const [osAberta, setOsAberta] = useState(false);
  useEffect(() => {
    let vale = true;
    const consultar = async () => {
      if (!isOpen || !initialData?.id || !activeTenantId) {
        setOsAberta(false);
        return;
      }
      const { data } = await supabase
        .from('manutencao_frota')
        .select('id')
        .eq('tenant_id', activeTenantId)
        .eq('maquina_id', initialData.id)
        .in('status', ['open', 'in_progress', 'waiting_parts'])
        .limit(1);
      if (vale) {
        setOsAberta(!!data?.length);
      }
    };
    consultar().catch(() => setOsAberta(false));
    return () => {
      vale = false;
    };
  }, [isOpen, initialData?.id, activeTenantId]);

  // último preço pago por litro: entra na sugestão do custo de referência
  const [precoCombustivel, setPrecoCombustivel] = useState<number | null>(null);
  useEffect(() => {
    let vale = true;
    const consultar = async () => {
      if (!isOpen || !activeTenantId) {
        return;
      }
      const { data } = await supabase
        .from('abastecimentos')
        .select('valor_total, litros')
        .eq('tenant_id', activeTenantId)
        .gt('valor_total', 0)
        .gt('litros', 0)
        .order('data', { ascending: false })
        .limit(1);
      const a = data?.[0];
      if (vale) {
        setPrecoCombustivel(a ? Number(a.valor_total) / Number(a.litros) : null);
      }
    };
    consultar().catch(() => setPrecoCombustivel(null));
    return () => {
      vale = false;
    };
  }, [isOpen, activeTenantId]);

  const [categories, setCategories] = useState<any[]>([]);
  const [farms, setFarms] = useState<any[]>([]);
  const [marcasOptions, setMarcasOptions] = useState<{ value: string; label: string }[]>([]);
  const [modelosOptions, setModelosOptions] = useState<{ value: string; label: string }[]>([]);

  const fetchCategories = async () => {
    if (!activeTenantId) {
      return;
    }
    const [catRes, farmsRes, machinesRes] = await Promise.all([
      supabase
        .from('categorias_sistema')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .eq('modulo', 'frota')
        .eq('is_active', true)
        .order('nome'),
      // O centro de custo da máquina é a fazenda dona do ativo (maquinas.fazenda_id).
      supabase.from('fazendas').select('id, nome').eq('tenant_id', activeTenantId).order('nome'),
      supabase.from('maquinas').select('marca, modelo').eq('tenant_id', activeTenantId),
    ]);
    if (catRes.data) {
      setCategories(catRes.data);
    }
    if (farmsRes.data) {
      setFarms(farmsRes.data);
      // Cadastro novo: já vem na fazenda em uso (ou na única fazenda do cliente).
      const sugerida =
        farmsRes.data.find((f) => f.id === activeFarmId)?.id ||
        (farmsRes.data.length === 1 ? farmsRes.data[0].id : '');
      if (!initialData && sugerida) {
        setFormData((prev: any) => (prev.unidade_id ? prev : { ...prev, unidade_id: sugerida }));
      }
    }

    if (machinesRes.data) {
      const uniqueMarcas = Array.from(
        new Set(machinesRes.data.map((m) => m.marca).filter(Boolean))
      );
      const uniqueModelos = Array.from(
        new Set(machinesRes.data.map((m) => m.modelo).filter(Boolean))
      );
      setMarcasOptions(uniqueMarcas.map((m) => ({ value: m as string, label: m as string })));
      setModelosOptions(uniqueModelos.map((m) => ({ value: m as string, label: m as string })));
    }
  };

  useEffect(() => {
    if (!isOpen) {
      return;
    }
    if (activeTenantId) {
      queueMicrotask(() => {
        fetchCategories();
      });
    }
  }, [isOpen, activeTenantId, actionId]);

  const handleCategoriaChange = async (val: string) => {
    setFormData({ ...formData, categoria: val });
    if (val && !categories.find((c) => String(c.nome) === val)) {
      try {
        const { error: erroCategoria } = await supabase.from('categorias_sistema').insert({
          tenant_id: activeTenantId,
          modulo: 'frota',
          nome: val,
          is_active: true,
        });
        if (erroCategoria) {
          throw erroCategoria;
        }
        toast.success(`Categoria "${val}" criada com sucesso.`);
        fetchCategories();
      } catch (err) {
        console.error('[MachineForm] Erro ao criar categoria:', err);
        toast.error('Erro ao salvar nova categoria.');
      }
    }
  };

  useEffect(() => {
    if (!isOpen) {
      return;
    }

    if (initialData) {
      const gravado = {
        nome: initialData.nome || '',
        patrimonio: initialData.patrimonio || '',
        marca: initialData.marca || '',
        modelo: initialData.modelo || '',
        categoria: initialData.categoria || '',
        horimetro_inicial: initialData.horimetro_atual?.toString() || '0',
        quilometragem_inicial: initialData.quilometragem_atual?.toString() || '0',
        placa: initialData.placa || '',
        // na edição, o que está vazio no cadastro abre vazio: um padrão aqui seria gravado como verdade
        ano_fabricacao: initialData.ano?.toString() || '',
        ano_modelo: initialData.ano_modelo?.toString() || '',
        status: initialData.status || 'active',
        classe: initialData.classe || 'OUTRO',
        chassi: initialData.chassi || '',
        combustivel: initialData.combustivel || '',
        capacidade_tanque: initialData.capacidade_tanque?.toString() || '',
        valor_compra: initialData.valor_compra?.toString() || '',
        aluguel_mensal: initialData.aluguel_mensal?.toString() || '',
        garantia_ate: initialData.garantia_ate?.toString() || '',
        garantia_obs: initialData.garantia_obs?.toString() || '',
        taxa_juros_aa: initialData.taxa_juros_aa?.toString() || '',
        data_aquisicao: initialData.data_aquisicao || '',
        medidor_aquisicao: initialData.medidor_aquisicao
          ? String(initialData.medidor_aquisicao)
          : '',
        vida_util_uso: initialData.vida_util_uso?.toString() || '',
        vida_util_anos: initialData.vida_util_anos?.toString() || '',
        valor_residual_pct: initialData.valor_residual_pct?.toString() || '',
        potencia: initialData.potencia?.toString() || '',
        peso_operacional: initialData.peso_operacional?.toString() || '',
        intervalo_revisao: initialData.intervalo_revisao?.toString() || '',
        consumo_estimado: initialData.consumo_estimado?.toString() || '',
        custo_hora_referencia: initialData.custo_hora_referencia?.toString() || '',
        consumo_alerta_atencao_pct: initialData.consumo_alerta_atencao_pct?.toString() || '',
        consumo_alerta_alto_pct: initialData.consumo_alerta_alto_pct?.toString() || '',
        data_proxima_revisao: initialData.data_proxima_revisao || '',
        observacoes: initialData.observacoes || '',
        // a unidade de medida é o tipo de medidor gravado; o centro de custo é a fazenda
        unidade_medida: usaKm(initialData.tipo_medidor) ? 'km' : 'horas',
        unidade_id: initialData.fazenda_id || '',
        propriedade: initialData.propriedade || 'Próprio',
        telemetry_id: initialData.telemetry_id || '',
        telemetry_provider: initialData.telemetry_provider || 'Nenhum',
      };
      gravadoRef.current = gravado;
      setFormData(gravado);
    }
  }, [initialData, isOpen, actionId]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    const schema = getMachineSchema(formData.unidade_medida, formData.classe === 'IMPLEMENTO');
    const parsed = schema.safeParse(formData);

    // máquina importada sem marca, placa ou chassi: não trava a edição do que já estava faltando
    const jaEstavaAssim = (campo: string) =>
      !!initialData &&
      campo !== 'unidade_id' &&
      (formData as Record<string, unknown>)[campo] === gravadoRef.current?.[campo];
    const issues = (parsed.error?.issues ?? []).filter((i) => !jaEstavaAssim(String(i.path[0])));

    if (issues.length > 0) {
      toast.error(
        <div>
          <strong style={{ display: 'block', marginBottom: '4px' }}>
            Verifique os campos obrigatórios:
          </strong>
          <ul style={{ margin: 0, paddingLeft: '18px', fontSize: '13px', lineHeight: '1.4' }}>
            {issues.map((err: any, idx: number) => (
              <li key={idx}>{err.message}</li>
            ))}
          </ul>
        </div>,
        { duration: 6000 }
      );
      return;
    }

    const faixaAtencao =
      formData.consumo_alerta_atencao_pct === '' ? 10 : Number(formData.consumo_alerta_atencao_pct);
    const faixaAlto =
      formData.consumo_alerta_alto_pct === '' ? 20 : Number(formData.consumo_alerta_alto_pct);
    if (faixaAtencao < 0 || faixaAlto < faixaAtencao || faixaAlto > 100) {
      showValidationAlert(
        'No alerta de consumo, o limite de "consumo alto" não pode ser menor que o de "atenção" (e vai até 100%).'
      );
      return;
    }

    setLoading(true);
    try {
      const sanitizedData = {
        ...formData,
        peso_operacional: formData.peso_operacional ? Number(formData.peso_operacional) : null,
        capacidade_tanque: formData.capacidade_tanque ? Number(formData.capacidade_tanque) : null,
        valor_compra: formData.valor_compra ? Number(formData.valor_compra) : null,
        consumo_estimado: formData.consumo_estimado ? Number(formData.consumo_estimado) : null,
        intervalo_revisao: formData.intervalo_revisao ? Number(formData.intervalo_revisao) : null,
        horimetro_inicial: formData.horimetro_inicial ? Number(formData.horimetro_inicial) : 0,
        quilometragem_inicial: formData.quilometragem_inicial
          ? Number(formData.quilometragem_inicial)
          : 0,
        potencia: formData.potencia ? Number(formData.potencia) : null,
      };
      await onSubmit(sanitizedData);
      clearDraft();
    } finally {
      setLoading(false);
    }
  };

  // Cadastro novo começa só com o essencial; na edição tudo aparece.
  const [abrirAvancado, setAvancado] = useState(false);
  const avancado = abrirAvancado || !!initialData;
  const sectionProgress = useMemo(() => {
    return {
      s1: !!(
        formData.nome.trim() &&
        formData.marca.trim() &&
        formData.modelo.trim() &&
        formData.categoria
      ),
      s2: !!(formData.unidade_id && formData.combustivel),
      s3: !!(formData.valor_compra || formData.intervalo_revisao),
      s5: !!formData.observacoes,
    };
  }, [formData]);

  const emKm = formData.unidade_medida === 'km';
  const dadosDepreciacao = {
    valorCompra: Number(formData.valor_compra) || 0,
    residualPct: formData.valor_residual_pct === '' ? null : Number(formData.valor_residual_pct),
    vidaUtil: formData.vida_util_uso === '' ? null : Number(formData.vida_util_uso),
    // rascunho gravado antes deste campo existir não o traz
    vidaAnos: Number(formData.vida_util_anos) || null,
    medidorAtual: Number((emKm ? formData.quilometragem_inicial : formData.horimetro_inicial) || 0),
    medidorAquisicao: Number(formData.medidor_aquisicao) || 0,
    tipo: formData.categoria,
    emKm,
  };
  const sugestaoCusto =
    formData.propriedade === 'Próprio'
      ? sugerirCustoReferencia({
          ...dadosDepreciacao,
          consumo: Number(formData.consumo_estimado) || null,
          precoCombustivel,
          temMotor: formData.classe !== 'IMPLEMENTO',
        })
      : null;

  const reqIndicator = <span style={{ color: '#ef4444', marginLeft: '2px' }}>*</span>;

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Máquina' : 'Nova Máquina / Veículo'}
      subtitle="Cadastre um novo ativo na sua frota."
      icon={Truck}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Ativo'}
      hideSubmit={!can('frota', 'write')}
    >
      {/* ══════════════════════════════════════════════════════════════════
          1 — IDENTIFICAÇÃO PRINCIPAL
      ══════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <SectionBadge
          step="PASSO 01"
          label="Identificação Principal"
          complete={sectionProgress.s1}
        />

        {/* Linha 1 */}
        <div
          className="tauze-input-grid"
          style={{
            display: 'grid',
            gridTemplateColumns: '1.2fr 2fr 1.2fr 1.2fr',
            gap: '16px',
            alignItems: 'flex-end',
            marginBottom: '16px',
          }}
        >
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Patrimônio / Frota
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="TR-01"
              value={formData.patrimonio}
              onChange={(e) => setFormData({ ...formData, patrimonio: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Truck size={14} /> Nome do Ativo {reqIndicator}
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: Trator John Deere 7J..."
              value={formData.nome}
              onChange={(e) => setFormData({ ...formData, nome: e.target.value.toUpperCase() })}
              required
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Settings size={14} /> Classe
            </label>
            <SearchableSelect
              value={formData.classe}
              onChange={(val: any) => setFormData({ ...formData, classe: val || 'OUTRO' })}
              options={CLASSES_MAQUINA}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Settings size={14} /> Categoria {reqIndicator}
            </label>
            <SearchableSelect
              value={formData.categoria}
              onChange={handleCategoriaChange}
              options={[
                { value: '', label: 'Selecionar...' },
                ...(categories || []).map((cat) => ({
                  value: String(cat.nome),
                  label: String(cat.nome),
                })),
              ]}
              creatable={true}
            />
          </div>
        </div>

        {/* Linha 2 */}
        <div
          className="tauze-input-grid grid-col-3"
          style={{ alignItems: 'flex-end', marginBottom: '16px' }}
        >
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Tag size={14} /> Marca {reqIndicator}
            </label>
            <SearchableSelect
              value={formData.marca}
              onChange={(val: any) => setFormData({ ...formData, marca: val })}
              options={marcasOptions}
              creatable={true}
              placeholder="Selecionar ou digitar..."
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Layers size={14} /> Modelo {reqIndicator}
            </label>
            <SearchableSelect
              value={formData.modelo}
              onChange={(val: any) => setFormData({ ...formData, modelo: val })}
              options={modelosOptions}
              creatable={true}
              placeholder="Selecionar ou digitar..."
            />
          </div>
          <div
            className="tauze-field-group"
            style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '8px' }}
          >
            <div>
              <label className="tauze-label" style={{ fontSize: '11px', whiteSpace: 'nowrap' }}>
                <Calendar size={12} /> Ano Fab.
              </label>
              <input
                className="tauze-input"
                type="text"
                inputMode="numeric"
                maxLength={4}
                placeholder="Ex: 2024"
                value={formData.ano_fabricacao}
                onChange={(e) =>
                  setFormData({ ...formData, ano_fabricacao: e.target.value.replace(/\D/g, '') })
                }
              />
            </div>
            <div>
              <label className="tauze-label" style={{ fontSize: '11px', whiteSpace: 'nowrap' }}>
                <Calendar size={12} /> Ano Mod.
              </label>
              <input
                className="tauze-input"
                type="text"
                inputMode="numeric"
                maxLength={4}
                placeholder="Ex: 2025"
                value={formData.ano_modelo}
                onChange={(e) =>
                  setFormData({ ...formData, ano_modelo: e.target.value.replace(/\D/g, '') })
                }
              />
            </div>
          </div>
        </div>

        {/* Linha 3 (Condicional de Placa vs Chassi) */}
        <div
          className="tauze-input-grid"
          style={{ display: 'grid', gridTemplateColumns: '1fr 2fr', gap: '16px' }}
        >
          <div className="tauze-field-group">
            <label
              className="tauze-label"
              style={{ fontWeight: formData.unidade_medida === 'km' ? 800 : 600 }}
            >
              <Hash size={14} /> Placa / Registro {formData.unidade_medida === 'km' && reqIndicator}
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="ABC-1234 ou ABC1D23"
              value={formData.placa}
              maxLength={8}
              onChange={(e) => {
                let val = e.target.value.toUpperCase().replace(/[^A-Z0-9]/g, '');
                if (val.length > 3) {
                  val = `${val.substring(0, 3)}-${val.substring(3, 7)}`;
                }
                setFormData({ ...formData, placa: val });
              }}
            />
          </div>
          <div className="tauze-field-group">
            <label
              className="tauze-label"
              style={{ fontWeight: formData.unidade_medida === 'horas' ? 800 : 600 }}
            >
              <Hash size={14} /> Chassi / Série{' '}
              {formData.unidade_medida === 'horas' && reqIndicator}
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Número de série..."
              value={formData.chassi}
              onChange={(e) => setFormData({ ...formData, chassi: e.target.value })}
            />
          </div>
        </div>
      </section>

      {/* ══════════════════════════════════════════════════════════════════
          2 — OPERAÇÃO E CONTROLE
      ══════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <SectionBadge step="PASSO 02" label="Operação e Controle" complete={sectionProgress.s2} />

        {/* Linha 1 */}
        <div
          className="tauze-input-grid"
          style={{
            display: 'grid',
            gridTemplateColumns: 'repeat(4, 1fr)',
            gap: '16px',
            marginBottom: '16px',
          }}
        >
          <div className="tauze-field-group">
            <label className="tauze-label">
              <MapPin size={14} /> Fazenda (Centro de Custo) {reqIndicator}
            </label>
            <SearchableSelect
              value={formData.unidade_id}
              onChange={(val: any) => setFormData({ ...formData, unidade_id: val })}
              options={[
                { value: '', label: 'Selecionar...' },
                ...(farms || []).map((f) => ({ value: String(f.id), label: String(f.nome) })),
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Settings size={14} /> Combustível
            </label>
            <SearchableSelect
              value={formData.combustivel}
              onChange={(val: any) => setFormData({ ...formData, combustivel: val })}
              options={[
                ...(formData.combustivel ? [] : [{ value: '', label: 'Não informado' }]),
                { value: 'Diesel', label: 'Diesel' },
                { value: 'Diesel S10', label: 'Diesel S10' },
                { value: 'Gasolina', label: 'Gasolina' },
                { value: 'Etanol', label: 'Etanol' },
              ]}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Cap. Tanque (L)
            </label>
            <CampoNumero
              casas={0}
              placeholder="Ex: 400"
              value={formData.capacidade_tanque}
              onChange={(e) => setFormData({ ...formData, capacidade_tanque: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Propriedade {reqIndicator}
            </label>
            <SearchableSelect
              value={formData.propriedade}
              onChange={(val: any) => setFormData({ ...formData, propriedade: val })}
              options={[
                { value: 'Próprio', label: 'Próprio' },
                { value: 'Alugado', label: 'Alugado' },
                { value: 'Comodato', label: 'Comodato' },
                { value: 'Terceiro', label: 'Terceiro' },
              ]}
            />
          </div>
        </div>

        {/* Linha 2 */}
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Gauge size={14} /> Unidade de Medida
            </label>
            <div
              className="tauze-form-radio-group"
              style={{
                gridTemplateColumns: 'repeat(2, 1fr)',
                height: '42px',
                padding: '4px',
                background: 'hsl(var(--bg-main))',
                border: '1px solid hsl(var(--border))',
                borderRadius: '8px',
                marginTop: '0',
              }}
            >
              {['horas', 'km'].map((t) => (
                <div
                  key={t}
                  className={`tauze-form-radio-item ${formData.unidade_medida === t ? 'active' : ''}`}
                  onClick={() =>
                    !initialData &&
                    setFormData({
                      ...formData,
                      unidade_medida: t,
                      // o intervalo sugerido acompanha a unidade (250 h x 10.000 km)
                      intervalo_revisao:
                        t === 'km' && formData.intervalo_revisao === '250'
                          ? '10000'
                          : t === 'horas' && formData.intervalo_revisao === '10000'
                            ? '250'
                            : formData.intervalo_revisao,
                    })
                  }
                  title={
                    initialData
                      ? 'Bloqueado: a unidade do medidor não muda depois do cadastro.'
                      : undefined
                  }
                  style={{
                    height: '100%',
                    padding: '0',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'center',
                    boxSizing: 'border-box',
                    background:
                      formData.unidade_medida === t ? 'hsl(var(--bg-card))' : 'transparent',
                    boxShadow: formData.unidade_medida === t ? '0 1px 3px rgba(0,0,0,0.1)' : 'none',
                    borderRadius: '6px',
                    cursor: initialData ? 'not-allowed' : 'pointer',
                    color:
                      formData.unidade_medida === t
                        ? 'hsl(var(--text-main))'
                        : 'hsl(var(--text-muted))',
                    transition: 'all 0.2s ease',
                  }}
                >
                  <span
                    style={{
                      textTransform: 'uppercase',
                      fontSize: '12px',
                      fontWeight: formData.unidade_medida === t ? 700 : 500,
                    }}
                  >
                    {t === 'horas' ? 'Horímetro' : 'Hodômetro'}
                  </span>
                </div>
              ))}
            </div>
          </div>

          {formData.unidade_medida === 'horas' ? (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Clock size={14} /> {initialData ? 'Horímetro Atual (h)' : 'Horímetro Inicial (h)'}{' '}
                {reqIndicator}
              </label>
              <div style={{ position: 'relative' }}>
                <CampoNumero
                  casas={1}
                  placeholder="Ex: 500"
                  value={formData.horimetro_inicial}
                  readOnly={!!initialData}
                  style={{
                    opacity: initialData ? 0.7 : 1,
                    background: initialData ? '#f8fafc' : undefined,
                    borderColor:
                      !initialData && formData.horimetro_inicial === '0' ? '#eab308' : undefined,
                  }}
                  title={
                    initialData
                      ? 'Bloqueado: o horímetro avança pelos abastecimentos e pelas ordens de serviço.'
                      : 'Crucial para o plano de manutenção'
                  }
                  onChange={(e) =>
                    !initialData && setFormData({ ...formData, horimetro_inicial: e.target.value })
                  }
                />
                {!!initialData && (
                  <Lock
                    size={14}
                    style={{
                      position: 'absolute',
                      right: '12px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      color: '#94a3b8',
                    }}
                  />
                )}
              </div>
            </div>
          ) : (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Gauge size={14} /> {initialData ? 'KM Atual' : 'KM Inicial'} {reqIndicator}
              </label>
              <div style={{ position: 'relative' }}>
                <CampoNumero
                  casas={1}
                  placeholder="Ex: 10000"
                  value={formData.quilometragem_inicial}
                  readOnly={!!initialData}
                  style={{
                    opacity: initialData ? 0.7 : 1,
                    background: initialData ? '#f8fafc' : undefined,
                    borderColor:
                      !initialData && formData.quilometragem_inicial === '0'
                        ? '#eab308'
                        : undefined,
                  }}
                  title={
                    initialData
                      ? 'Bloqueado: o hodômetro avança pelos abastecimentos e pelas ordens de serviço.'
                      : 'Crucial para o plano de manutenção'
                  }
                  onChange={(e) =>
                    !initialData &&
                    setFormData({ ...formData, quilometragem_inicial: e.target.value })
                  }
                />
                {!!initialData && (
                  <Lock
                    size={14}
                    style={{
                      position: 'absolute',
                      right: '12px',
                      top: '50%',
                      transform: 'translateY(-50%)',
                      color: '#94a3b8',
                    }}
                  />
                )}
              </div>
            </div>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Potência (cv)
            </label>
            <CampoNumero
              casas={0}
              placeholder="Ex: 125"
              value={formData.potencia}
              onChange={(e) => setFormData({ ...formData, potencia: e.target.value })}
            />
          </div>
        </div>
      </section>

      {/* ══════════════════════════════════════════════════════════════════
          3 — INDICADORES E MANUTENÇÃO
      ══════════════════════════════════════════════════════════════════ */}
      {!avancado && (
        <button
          type="button"
          className="glass-btn secondary"
          onClick={() => setAvancado(true)}
          style={{ marginBottom: '16px' }}
        >
          Mostrar custos, depreciação e revisão (opcional)
        </button>
      )}
      <section className="tauze-form-section" style={{ display: avancado ? undefined : 'none' }}>
        <SectionBadge
          step="PASSO 03"
          label="Indicadores Financeiros e Manutenção"
          complete={sectionProgress.s3}
        />
        <div className="tauze-input-grid grid-col-3" style={{ marginBottom: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Peso Op. (kg)
            </label>
            <CampoNumero
              casas={0}
              placeholder="Ex: 5800"
              value={formData.peso_operacional}
              onChange={(e) => setFormData({ ...formData, peso_operacional: e.target.value })}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Meta Consumo (
              {formData.unidade_medida === 'horas' ? 'L/h' : 'km/L'})
            </label>
            <CampoNumero
              casas={2}
              placeholder={formData.unidade_medida === 'horas' ? 'Ex: 14.5' : 'Ex: 8.5'}
              value={formData.consumo_estimado}
              onChange={(e) => setFormData({ ...formData, consumo_estimado: e.target.value })}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Valor Compra (R$)
            </label>
            <CampoMoeda
              placeholder="0.00"
              value={formData.valor_compra}
              onChange={(e) => setFormData({ ...formData, valor_compra: e.target.value })}
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-2" style={{ marginBottom: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Aluguel mensal (R$) — máquina alugada
            </label>
            <CampoMoeda
              min="0"
              placeholder="0.00"
              value={formData.aluguel_mensal}
              onChange={(e) => setFormData({ ...formData, aluguel_mensal: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Juros do capital (% ao ano; 0 desliga)
            </label>
            <CampoNumero
              casas={2}
              min="0"
              max="100"
              placeholder="Padrão: 6"
              value={formData.taxa_juros_aa}
              onChange={(e) => setFormData({ ...formData, taxa_juros_aa: e.target.value })}
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-2" style={{ marginBottom: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Avisar &quot;atenção&quot; acima de (% da meta)
            </label>
            <CampoNumero
              casas={0}
              min="0"
              max="100"
              placeholder="Padrão: 10"
              value={formData.consumo_alerta_atencao_pct}
              onChange={(e) =>
                setFormData({ ...formData, consumo_alerta_atencao_pct: e.target.value })
              }
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Marcar &quot;consumo alto&quot; acima de (% da meta)
            </label>
            <CampoNumero
              casas={0}
              min="0"
              max="100"
              placeholder="Padrão: 20"
              value={formData.consumo_alerta_alto_pct}
              onChange={(e) =>
                setFormData({ ...formData, consumo_alerta_alto_pct: e.target.value })
              }
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-2" style={{ marginBottom: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Data da compra
            </label>
            <input
              className="tauze-input"
              type="date"
              value={formData.data_aquisicao}
              onChange={(e) => setFormData({ ...formData, data_aquisicao: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Leitura na compra (
              {formData.unidade_medida === 'horas' ? 'h' : 'km'})
            </label>
            <CampoNumero
              casas={1}
              min="0"
              placeholder="0 se comprou novo"
              value={formData.medidor_aquisicao}
              onChange={(e) => setFormData({ ...formData, medidor_aquisicao: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Vida útil (
              {formData.unidade_medida === 'horas' ? 'horas' : 'km'})
            </label>
            <CampoNumero
              casas={0}
              min="1"
              placeholder={`Padrão: ${padraoDepreciacao(formData.categoria, formData.unidade_medida === 'km').vidaUtil.toLocaleString('pt-BR')}`}
              value={formData.vida_util_uso}
              onChange={(e) => setFormData({ ...formData, vida_util_uso: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="maq-vida-anos">
              <Calendar size={14} /> Vida útil (anos)
            </label>
            <CampoNumero
              id="maq-vida-anos"
              casas={0}
              min="1"
              max="50"
              placeholder={`Padrão: ${vidaAnosPadrao(formData.categoria)}`}
              value={formData.vida_util_anos}
              onChange={(e) => setFormData({ ...formData, vida_util_anos: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="maq-custo-ref">
              <DollarSign size={14} /> Custo de referência por{' '}
              {formData.unidade_medida === 'km' ? 'km' : 'hora'} (R$)
            </label>
            <CampoMoeda
              id="maq-custo-ref"
              min="0"
              placeholder="Só da máquina, sem o operador"
              value={formData.custo_hora_referencia}
              onChange={(e) => setFormData({ ...formData, custo_hora_referencia: e.target.value })}
            />
            {sugestaoCusto && !formData.custo_hora_referencia && (
              <div className="tauze-field-hint">
                Sugestão para começar:{' '}
                {sugestaoCusto.valor.toLocaleString('pt-BR', {
                  style: 'currency',
                  currency: 'BRL',
                })}{' '}
                por {emKm ? 'km' : 'hora'} ({sugestaoCusto.partes}).
                {sugestaoCusto.semCombustivel &&
                  ' Falta o combustível: informe a meta de consumo e lance um abastecimento.'}{' '}
                <button
                  type="button"
                  className="text-btn"
                  style={{ textDecoration: 'underline', fontWeight: 700 }}
                  onClick={() =>
                    setFormData({ ...formData, custo_hora_referencia: String(sugestaoCusto.valor) })
                  }
                >
                  Usar este valor
                </button>
              </div>
            )}
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <DollarSign size={14} /> Valor de revenda esperado (%)
            </label>
            <CampoNumero
              casas={0}
              min="0"
              max="90"
              placeholder={`Padrão: ${padraoDepreciacao(formData.categoria, formData.unidade_medida === 'km').residualPct}`}
              value={formData.valor_residual_pct}
              onChange={(e) => setFormData({ ...formData, valor_residual_pct: e.target.value })}
            />
          </div>
          <div
            className="tauze-field-group"
            style={{ gridColumn: '1 / -1', fontSize: '13px', fontWeight: 700 }}
          >
            {formData.propriedade === 'Próprio'
              ? textoDepreciacao(dadosDepreciacao)
              : 'Máquina que não é da fazenda não entra na depreciação do DRE.'}
            <span style={{ fontWeight: 400, color: 'hsl(var(--text-muted))' }}>
              {' '}
              Valores em branco usam a referência de mercado para o tipo; confirme com seu contador.
            </span>
          </div>
        </div>

        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Settings size={14} /> Revisão Base Preventiva (
              {formData.unidade_medida === 'horas' ? 'h' : 'km'})
            </label>
            <CampoNumero
              casas={0}
              placeholder={formData.unidade_medida === 'horas' ? 'Ex: 250' : 'Ex: 10000'}
              value={formData.intervalo_revisao}
              onChange={(e) => setFormData({ ...formData, intervalo_revisao: e.target.value })}
            />
          </div>
        </div>
      </section>

      {/* ══════════════════════════════════════════════════════════════════
          5 — STATUS E OBSERVAÇÕES
      ══════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section" style={{ marginBottom: 0 }}>
        <SectionBadge step="PASSO 04" label="Status e Observações" complete={sectionProgress.s5} />

        {/* HEADER DE STATUS (Business Rule) */}
        <div style={{ marginBottom: '24px' }}>
          <h4
            className="tauze-label"
            style={{ marginBottom: '12px', display: 'flex', alignItems: 'center', gap: '6px' }}
          >
            <Activity size={14} /> Status Atual da Máquina
          </h4>
          {osAberta && (
            <p className="tauze-field-hint" role="note">
              Há ordem de serviço aberta para esta máquina: conclua a OS ou use "Liberar máquina"
              para voltar a Operacional.
            </p>
          )}
          <div
            className="tauze-form-radio-group"
            style={{ gridTemplateColumns: 'repeat(3, 1fr)', marginTop: 0 }}
          >
            <div
              className={`tauze-form-radio-item ${formData.status === 'active' ? 'active-operacional' : ''}`}
              aria-disabled={osAberta && initialData?.status !== 'active'}
              onClick={() => {
                if (osAberta && initialData?.status !== 'active') {
                  toast.error(
                    'Há ordem de serviço aberta: a máquina não volta a Operacional por aqui.'
                  );
                  return;
                }
                setFormData({ ...formData, status: 'active' });
              }}
            >
              Operacional
            </div>
            <div
              className={`tauze-form-radio-item ${formData.status === 'maintenance' ? 'active-manutencao' : ''}`}
              onClick={() => setFormData({ ...formData, status: 'maintenance' })}
            >
              Em Manutenção
            </div>
            <div
              className={`tauze-form-radio-item ${formData.status === 'broken' ? 'active-parado' : ''}`}
              onClick={() => setFormData({ ...formData, status: 'broken' })}
            >
              Quebrado
            </div>
            <div
              className={`tauze-form-radio-item ${formData.status === 'reforming' ? 'active-reforma' : ''}`}
              onClick={() => setFormData({ ...formData, status: 'reforming' })}
            >
              Em Reforma
            </div>
            <div
              className={`tauze-form-radio-item ${formData.status === 'inactive' ? 'active-inativa' : ''}`}
              onClick={() => setFormData({ ...formData, status: 'inactive' })}
            >
              Inativo
            </div>
          </div>
        </div>

        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label">Garantia até</label>
            <input
              className="tauze-input"
              type="date"
              value={formData.garantia_ate}
              onChange={(e) => setFormData({ ...formData, garantia_ate: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">O que a garantia cobre</label>
            <input
              className="tauze-input"
              placeholder="Ex.: motor e transmissão, concessionária X"
              value={formData.garantia_obs}
              onChange={(e) => setFormData({ ...formData, garantia_obs: e.target.value })}
            />
          </div>
        </div>

        {initialData?.id && <MachineCostBreakdown maquinaId={initialData.id} />}

        {initialData?.id && <MachineLubricants maquinaId={initialData.id} />}

        {initialData?.id && <MachineOccurrences maquinaId={initialData.id} />}

        {initialData?.id && (
          <MachineQrLabel maquinaId={initialData.id} nome={String(initialData.nome || 'Máquina')} />
        )}

        {initialData?.id && (
          <MachineMeterAndRelease
            maquina={initialData}
            onChanged={(patch) => {
              if (patch.status) {
                setFormData((prev: any) => ({ ...prev, status: patch.status }));
              }
              if (patch.leitura !== undefined) {
                setFormData((prev: any) => ({
                  ...prev,
                  horimetro_inicial: String(patch.leitura),
                  quilometragem_inicial: String(patch.leitura),
                }));
              }
            }}
          />
        )}

        <div className="tauze-input-grid grid-col-1">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Observações Gerais
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              placeholder="Histórico de avarias, notas sobre garantia ou especificações extras..."
              value={formData.observacoes}
              onChange={(e) => setFormData({ ...formData, observacoes: e.target.value })}
              rows={3}
            />
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
