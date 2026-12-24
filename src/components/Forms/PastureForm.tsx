import { concordar, quantos } from '../../lib/concordar';
import React, { useState, useEffect, useCallback, useMemo } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';
import { useFazendaPadrao } from '../../hooks/useFazendaPadrao';
import { z } from 'zod';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import { useParametrosPecuaria } from '../../hooks/useParametrosPecuaria';

import {
  MapPin,
  Maximize,
  Tag,
  Trees,
  Activity,
  Calendar,
  Sprout,
  Shield,
  Sun,
  Flame,
  AlertTriangle,
  Lightbulb,
  Info,
  Droplets,
  Layers,
  RotateCcw,
  CheckCircle,
  XCircle,
  GitBranch,
  Clock,
} from 'lucide-react';
import { CampoMoeda, CampoNumero } from '../../components/Form/CampoNumero';
import { SidePanel } from '../Layout/SidePanel';
import { avisosDoPasto } from '../../utils/limitesZootecnicos';
import { confirmar } from '../../lib/dialogos';
import { SearchableSelect } from './SearchableSelect';
import { supabase } from '../../lib/supabase';
import { DateInput } from '../../components/Form/DateInput';
import {
  DEGRADACAO_NIVEIS,
  FATOR_CAPACIDADE_SECA,
  areaHectares,
  alturaManejoSugerida,
  sugerirPiquetes,
  calendarioRotacao,
  capacidadeSugeridaUaHa,
  centroideTexto,
  parseKmlPoligono,
} from '../../utils/pastagem';
import toast from 'react-hot-toast';
import {
  FORRAGEIRAS_OPTIONS,
  SISTEMAS_PASTEJO,
  TOPOGRAFIA_OPTIONS,
  TIPO_SOLO_OPTIONS,
  AGUA_OPTIONS,
  ESTADO_CERCA_OPTIONS,
  SOMBREAMENTO_OPTIONS,
  PLANTAS_DANINHAS_OPTIONS,
  PASTURE_STATUS,
  CARENCIA_ATENCAO_DIAS,
  CAPACIDADE_UA_HA_PADRAO,
  pressaoNivel,
  diasDesdeData,
} from '../../constants/livestock';
import { numeroDoTexto, textoDeNumero } from '../../utils/numeroDoTexto';

// ---------------------------------------------------------------------------
// Regex de validação de coordenadas  Ex: -15.7801, -47.9292
// ---------------------------------------------------------------------------
const COORDS_REGEX = /^-?\d{1,3}(\.\d+)?,\s*-?\d{1,3}(\.\d+)?$/;

/** Formato válido E dentro dos limites geográficos (lat −90..90, long −180..180). */
const coordenadasValidas = (value: string): boolean => {
  const v = value.trim();
  if (!COORDS_REGEX.test(v)) {
    return false;
  }
  const [lat, lng] = v.split(',').map((n) => parseFloat(n));
  return Math.abs(lat) <= 90 && Math.abs(lng) <= 180;
};

interface PastureFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
}

const NAO_AVALIADO = { value: '', label: 'Não avaliado' };

export const PastureForm: React.FC<PastureFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
}) => {
  const { activeTenantId } = useTenant();
  const { activeFarmId } = useFarmFilter();
  const { carenciaAdubacaoDias } = useParametrosPecuaria();

  const INITIAL_FORM = {
    nome: '',
    area: '',
    capacidade_ua: String(CAPACIDADE_UA_HA_PADRAO),
    tipo_capim: '',
    status: PASTURE_STATUS.GRAZING as string,
    data_ultima_fertilizacao: '',
    // ninguém avaliou ainda: gravar "Bom" ou "Latossolo" sozinho virava informação falsa (V-16)
    topografia: '',
    tipo_solo: '',
    agua: '',
    observacoes: '',
    // A fazenda ativa já vem selecionada: faz parte do estado inicial, senão só
    // abrir o formulário já contaria como "rascunho" digitado.
    fazenda_id: activeFarmId || '',
    estado_cerca: '',
    sombreamento: '',
    plantas_daninhas: '',
    sistema_pastejo: 'Contínuo',
    coordenadas: '',
    // Campos condicionais — Rotacionado
    num_piquetes: '',
    dias_ocupacao: '',
    dias_descanso: '',
    // Campo condicional — Diferido
    data_diferimento: '',
    // Manejo avançado
    data_inicio_rotacao: '',
    nivel_degradacao: '',
    custo_formacao_ha: '',
    custo_manutencao_ha_ano: '',
    modulo: '',
    altura_entrada_cm: '',
    altura_saida_cm: '',
    dias_ocupacao_alvo: '',
    dias_descanso_alvo: '',
    intervalo_adubacao_dias: '',
    poligono: null as [number, number][] | null,
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `pasture_form_${activeTenantId}`,
    initialState: INITIAL_FORM,
    isOpen,
    isEditMode: !!initialData,
  });

  const [farms, setFarms] = useState<any[]>([]);
  const [coordsError, setCoordsError] = useState('');
  const [loading, setLoading] = useState(false);

  // ── Buscar fazendas ──────────────────────────────────────────────────────
  const fetchFarms = useCallback(async () => {
    try {
      const { data } = await supabase
        .from('fazendas')
        .select('id, nome')
        .eq('tenant_id', activeTenantId);
      if (data) {
        setFarms(data);
      }
    } catch (err) {
      console.error('Error fetching farms:', err);
    }
  }, [activeTenantId]);

  useEffect(() => {
    if (!isOpen) {
      return;
    }
    // eslint-disable-next-line react-hooks/set-state-in-effect -- carga inicial ao abrir o painel
    fetchFarms();
  }, [isOpen, fetchFarms]);

  // ── Pré-selecionar fazenda ativa (P0) ────────────────────────────────────
  useEffect(() => {
    if (!isOpen || !!initialData || !activeFarmId) {
      return;
    }
    setFormData((prev: typeof INITIAL_FORM) => ({
      ...prev,
      fazenda_id: activeFarmId,
    }));
  }, [isOpen, activeFarmId, initialData]);

  useFazendaPadrao({
    ativo: isOpen && !initialData,
    fazendas: farms,
    aplicar: (id) =>
      setFormData((p: typeof INITIAL_FORM) => (p.fazenda_id ? p : { ...p, fazenda_id: id })),
  });

  // ── Preencher form no modo edição ────────────────────────────────────────
  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }
    setFormData({
      nome: initialData.nome || '',
      area: initialData.area ? textoDeNumero(initialData.area) : '',
      capacidade_ua: initialData.capacidade_ua?.toString() || String(CAPACIDADE_UA_HA_PADRAO),
      tipo_capim: initialData.tipo_capim || '',
      status: initialData.status || PASTURE_STATUS.GRAZING,
      data_ultima_fertilizacao: initialData.data_ultima_fertilizacao || '',
      topografia: initialData.topografia || '',
      tipo_solo: initialData.tipo_solo || '',
      agua: initialData.agua || '',
      observacoes: initialData.observacoes || '',
      fazenda_id: initialData.fazenda_id || '',
      estado_cerca: initialData.estado_cerca || '',
      sombreamento: initialData.sombreamento || '',
      plantas_daninhas: initialData.plantas_daninhas || '',
      sistema_pastejo: initialData.sistema_pastejo || 'Contínuo',
      coordenadas: initialData.coordenadas || '',
      num_piquetes: initialData.num_piquetes?.toString() || '',
      dias_ocupacao: initialData.dias_ocupacao?.toString() || '',
      dias_descanso: initialData.dias_descanso?.toString() || '',
      data_diferimento: initialData.data_diferimento || '',
      data_inicio_rotacao: initialData.data_inicio_rotacao || '',
      nivel_degradacao: initialData.nivel_degradacao?.toString() || '',
      custo_formacao_ha: initialData.custo_formacao_ha?.toString() || '',
      custo_manutencao_ha_ano: initialData.custo_manutencao_ha_ano?.toString() || '',
      modulo: initialData.modulo || '',
      altura_entrada_cm: initialData.altura_entrada_cm?.toString() || '',
      altura_saida_cm: initialData.altura_saida_cm?.toString() || '',
      dias_ocupacao_alvo: initialData.dias_ocupacao_alvo?.toString() || '',
      dias_descanso_alvo: initialData.dias_descanso_alvo?.toString() || '',
      intervalo_adubacao_dias: initialData.intervalo_adubacao_dias?.toString() || '',
      poligono: Array.isArray(initialData.poligono) ? initialData.poligono : null,
    });
  }, [isOpen, initialData]);

  // ── Cálculos derivados ───────────────────────────────────────────────────
  const areaNum = parseFloat(formData.area) || 0;
  const capNum = parseFloat(formData.capacidade_ua) || 0;

  const totalCapacity = areaNum > 0 && capNum > 0 ? (areaNum * capNum).toFixed(1) : null;

  // Lotação sugerida para a forrageira e importação de KML
  const capacidadeSugerida = capacidadeSugeridaUaHa(formData.tipo_capim);
  const calendarioPreview = React.useMemo(
    () =>
      calendarioRotacao({
        sistema_pastejo: formData.sistema_pastejo,
        num_piquetes: formData.num_piquetes,
        dias_ocupacao: formData.dias_ocupacao,
        data_inicio_rotacao: formData.data_inicio_rotacao,
      }),
    [
      formData.sistema_pastejo,
      formData.num_piquetes,
      formData.dias_ocupacao,
      formData.data_inicio_rotacao,
    ]
  );

  const handleKmlFile = async (file: File | undefined) => {
    if (!file) {
      return;
    }
    if (file.size > 5 * 1024 * 1024) {
      toast.error('Arquivo KML muito grande (máximo 5 MB).');
      return;
    }
    const pontos = parseKmlPoligono(await file.text());
    if (!pontos) {
      toast.error('Não encontrei um polígono válido (mínimo 3 pontos) neste KML.');
      return;
    }
    const ha = areaHectares(pontos);
    setFormData({
      ...formData,
      poligono: pontos,
      coordenadas: centroideTexto(pontos),
      area: formData.area ? formData.area : ha.toFixed(2),
    });
    toast.success(
      `Polígono importado: ${pontos.length} pontos, ${ha.toFixed(2)} ha.${
        formData.area ? ' A área informada foi mantida.' : ' Área preenchida pelo polígono.'
      }`
    );
  };

  // Dias desde a última fertilização
  const daysSinceFertilization = React.useMemo(() => {
    return diasDesdeData(formData.data_ultima_fertilizacao);
  }, [formData.data_ultima_fertilizacao]);

  // ── Diagnóstico de carência química (P1 — 3 faixas corretas) ────────────
  const carenciaStatus = React.useMemo(() => {
    if (daysSinceFertilization === null) {
      return null;
    }
    if (daysSinceFertilization < 0) {
      return null;
    } // data futura
    if (daysSinceFertilization < carenciaAdubacaoDias) {
      return 'blocked';
    } // dentro da carência configurada (padrão 30 dias)
    if (daysSinceFertilization < CARENCIA_ATENCAO_DIAS) {
      return 'caution';
    } // 30–89 dias
    return 'ok'; // >= 90 dias
  }, [daysSinceFertilization, carenciaAdubacaoDias]);

  // Período de descanso calculado para sistema rotacionado
  const periodoDescansoCalculado = React.useMemo(() => {
    const piquetes = parseInt(formData.num_piquetes) || 0;
    const diasOcup = parseInt(formData.dias_ocupacao) || 0;
    if (piquetes >= 2 && diasOcup > 0) {
      return (piquetes - 1) * diasOcup;
    }
    return null;
  }, [formData.num_piquetes, formData.dias_ocupacao]);

  // Pressão de pastejo (UA atual / capacidade total) — mostrada apenas em edição
  const pressaoPastejo = React.useMemo(() => {
    if (!initialData?.lotacao || !totalCapacity) {
      return null;
    }
    const lotacaoNum = numeroDoTexto(initialData.lotacao);
    const cap = parseFloat(totalCapacity);
    if (isNaN(lotacaoNum) || cap <= 0) {
      return null;
    }
    return ((lotacaoNum / cap) * 100).toFixed(0);
  }, [initialData, totalCapacity]);

  const pressaoNv = pressaoPastejo !== null ? pressaoNivel(parseInt(pressaoPastejo)).nivel : null;

  // Condições que recomendam status não-pastejo
  const needsAttention =
    formData.plantas_daninhas === 'Alta Infestação' ||
    formData.estado_cerca === 'Ruim' ||
    formData.estado_cerca === 'Necessita Reparo' ||
    carenciaStatus === 'blocked';

  // ── Validação de coordenadas ─────────────────────────────────────────────
  const handleCoordsChange = (value: string) => {
    setFormData({ ...formData, coordenadas: value });
    if (value && !coordenadasValidas(value)) {
      setCoordsError(
        'Coordenada inválida. Use "latitude, longitude" (lat até ±90, long até ±180). Ex: -15.7801, -47.9292'
      );
    } else {
      setCoordsError('');
    }
  };

  // Erros de validação por campo (nome, area, capacidade_ua, tipo_capim).
  const [rawFieldErrors, setFieldErrors] = useState<Record<string, string>>({});
  // O erro some assim que o campo fica válido (derivado, sem efeito).
  const fieldErrors = useMemo(() => {
    const n = { ...rawFieldErrors };
    if (n.nome && formData.nome.trim().length >= 2) {
      delete n.nome;
    }
    if (n.area && Number(formData.area) >= 0.01) {
      delete n.area;
    }
    if (n.capacidade_ua && Number(formData.capacidade_ua) >= 0.1) {
      delete n.capacidade_ua;
    }
    if (n.tipo_capim && String(formData.tipo_capim ?? '').trim().length >= 2) {
      delete n.tipo_capim;
    }
    return n;
  }, [rawFieldErrors, formData.nome, formData.area, formData.capacidade_ua, formData.tipo_capim]);

  // ── Submit com validações P0 ─────────────────────────────────────────────
  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();

    const pastureSchema = z.object({
      nome: z.string().trim().min(2, 'O nome do pasto é obrigatório (mínimo 2 caracteres)'),
      area: z.coerce.number().min(0.01, 'A área do pasto deve ser maior que zero'),
      capacidade_ua: z.coerce.number().min(0.1, 'A capacidade deve ser de pelo menos 0,1 UA/ha'),
      tipo_capim: z.string().trim().min(2, 'Informe a forrageira / capim do pasto'),
    });

    try {
      pastureSchema.parse({
        nome: formData.nome,
        area: formData.area,
        capacidade_ua: formData.capacidade_ua,
        tipo_capim: formData.tipo_capim ?? '',
      });
    } catch (err) {
      if (err instanceof z.ZodError) {
        // Erro NO campo (e não um banner por cima do rodapé): marca, rola até o 1º inválido
        // e foca. O toast curto fica no topo e não cobre o botão Salvar.
        const erros: Record<string, string> = {};
        err.issues.forEach((i) => {
          const chave = String(i.path[0] ?? '');
          if (chave && !erros[chave]) {
            erros[chave] = i.message;
          }
        });
        setFieldErrors(erros);
        const ordem = ['nome', 'area', 'capacidade_ua', 'tipo_capim'];
        const primeiro = ordem.find((k) => erros[k]);
        if (primeiro) {
          const el = document.getElementById(`pasture-field-${primeiro}`);
          el?.scrollIntoView({ behavior: 'smooth', block: 'center' });
          (el?.querySelector('input,select,button') as HTMLElement | null)?.focus({
            preventScroll: true,
          });
        }
        toast.error(
          `Corrija ${Object.keys(erros).length === 1 ? 'o campo destacado' : 'os campos destacados'} para salvar o pasto.`,
          { id: 'pasture-validation', position: 'top-center', duration: 4000 }
        );
        return;
      }
    }
    setFieldErrors({});

    if (formData.coordenadas && !coordenadasValidas(formData.coordenadas)) {
      toast.error(
        'Coordenadas inválidas: latitude até ±90 e longitude até ±180 (ex.: -15.7801, -47.9292).'
      );
      return;
    }

    // Datas de manejo não podem estar no futuro (adubação/rotação já feitas).
    const agora = new Date();
    const hoje = `${agora.getFullYear()}-${String(agora.getMonth() + 1).padStart(2, '0')}-${String(agora.getDate()).padStart(2, '0')}`;
    const futuras: Array<[string, string | undefined]> = [
      ['última adubação', formData.data_ultima_fertilizacao],
      [
        'início da rotação',
        formData.sistema_pastejo === 'Rotacionado' ? formData.data_inicio_rotacao : '',
      ],
    ];
    const futura = futuras.find(([, d]) => d && d > hoje);
    if (futura) {
      toast.error(`A data de ${futura[0]} não pode ser futura.`);
      return;
    }

    // Nome duplicado na mesma fazenda (ignorando maiúsculas e o próprio registro em edição)
    try {
      const nomeBusca = formData.nome.trim().replace(/[\\%_]/g, (c) => `\\${c}`);
      const fazendaAlvo = formData.fazenda_id || activeFarmId || '';
      let dupQuery = supabase
        .from('pastos')
        .select('id')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .ilike('nome', nomeBusca)
        .limit(5);
      if (fazendaAlvo) {
        dupQuery = dupQuery.eq('fazenda_id', fazendaAlvo);
      }
      const { data: dups } = await dupQuery;
      if ((dups || []).some((d: any) => d.id !== initialData?.id)) {
        toast.error(
          `Já existe um pasto chamado "${formData.nome.trim()}" nesta fazenda. Use outro nome.`
        );
        return;
      }
    } catch {
      // checagem de duplicidade é auxiliar: se a consulta falhar, o servidor segue valendo
    }

    // Área acima da fazenda e lotação fora do comum: mostra os números e pede confirmação.
    const mudouArea =
      !initialData ||
      Number(formData.area) !== Number(initialData.area) ||
      formData.fazenda_id !== (initialData.fazenda_id || '');
    const mudouCapacidade =
      !initialData || Number(formData.capacidade_ua) !== Number(initialData.capacidade_ua);
    if (mudouArea || mudouCapacidade) {
      const fazendaId = formData.fazenda_id || activeFarmId || '';
      let areaOutros = 0;
      let fazenda = null;
      if (mudouArea && fazendaId) {
        const [resFazenda, resPastos] = await Promise.all([
          supabase
            .from('fazendas')
            .select('nome, area_util, area_total')
            .eq('tenant_id', activeTenantId)
            .eq('id', fazendaId)
            .maybeSingle(),
          supabase
            .from('pastos')
            .select('id, area')
            .eq('tenant_id', activeTenantId)
            .eq('fazenda_id', fazendaId)
            .is('deleted_at', null),
        ]);
        if (resFazenda.error || resPastos.error) {
          toast(
            'Não foi possível conferir a área da fazenda agora. O pasto será salvo assim mesmo.'
          );
        } else {
          fazenda = resFazenda.data;
          areaOutros = (resPastos.data || [])
            .filter((p: any) => p.id !== initialData?.id)
            .reduce((s: number, p: any) => s + (Number(p.area) || 0), 0);
        }
      }
      const avisos = avisosDoPasto({
        area: Number(formData.area),
        capacidadeUaHa: mudouCapacidade ? Number(formData.capacidade_ua) : 0,
        areaOutros,
        fazenda,
      });
      if (
        avisos.length > 0 &&
        !(await confirmar(avisos.join('\n\n'), {
          confirmText: 'Salvar mesmo assim',
          cancelText: 'Corrigir',
          variant: 'warning',
        }))
      ) {
        return;
      }
    }

    // O que aparece na tela é o que grava: o descanso calculado vale quando o
    // campo foi deixado em branco, e campos de outro sistema de pastejo não vazam.
    const payload = {
      ...formData,
      dias_descanso: isRotacionado
        ? formData.dias_descanso || (periodoDescansoCalculado?.toString() ?? '')
        : '',
      num_piquetes: isRotacionado ? formData.num_piquetes : '',
      dias_ocupacao: isRotacionado ? formData.dias_ocupacao : '',
      data_diferimento: isDiferido ? formData.data_diferimento : '',
      data_inicio_rotacao: isRotacionado ? formData.data_inicio_rotacao : '',
    };

    setLoading(true);
    try {
      await onSubmit(payload);
      clearDraft();
    } catch {
      // Falha já sinalizada (toast) por quem salvou: mantém o rascunho para nova tentativa.
    } finally {
      setLoading(false);
    }
  };

  const isRotacionado = formData.sistema_pastejo === 'Rotacionado';
  const alturaRef = alturaManejoSugerida(formData.tipo_capim);
  const isDiferido = formData.sistema_pastejo === 'Diferido';

  // ── Render ────────────────────────────────────────────────────────────────
  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Pasto' : 'Novo Pasto'}
      subtitle="Cadastre e gerencie as áreas de pastagem."
      icon={Trees}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Pasto'}
      size="large"
    >
      {/* Layout responsivo pela LARGURA DO PAINEL (não da janela): em painel estreito os
          grids de 2/3 colunas viram coluna única e nenhum campo (ex.: Forrageira) colapsa. */}
      <span className="pasture-form-anchor" style={{ display: 'none' }} />
      <style>{`
        .tauze-sidepanel-content:has(.pasture-form-anchor) { container-type: inline-size; }
        .tauze-sidepanel-content:has(.pasture-form-anchor) .tauze-input-grid > * { min-width: 0; }
        @container (max-width: 640px) {
          .tauze-sidepanel-content:has(.pasture-form-anchor) .tauze-input-grid {
            grid-template-columns: minmax(0, 1fr);
          }
          .tauze-sidepanel-content:has(.pasture-form-anchor) .tauze-input-grid > * {
            grid-column: 1 / -1 !important;
          }
          .tauze-sidepanel-content:has(.pasture-form-anchor) .pasture-summary-metrics {
            grid-template-columns: minmax(0, 1fr) !important;
          }
        }
      `}</style>

      {/* ════════════════════════════════════════════════════════════════
          SEÇÃO 1 — IDENTIFICAÇÃO DA ÁREA
      ════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Dados Principais</h4>
        </div>

        <div className="tauze-input-grid grid-col-3">
          {/* Fazenda */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Trees size={14} /> Fazenda / Unidade{' '}
              <span style={{ color: 'var(--danger, #ef4444)' }}>*</span>
            </label>
            <SearchableSelect
              value={formData.fazenda_id}
              onChange={(val: any) => setFormData({ ...formData, fazenda_id: val })}
              options={[
                { value: '', label: 'Selecione uma fazenda...' },
                ...farms.map((f) => ({ value: String(f.id), label: f.nome })),
              ]}
            />
          </div>

          {/* Nome do Pasto */}
          <div
            id="pasture-field-nome"
            className="tauze-field-group"
            style={{ gridColumn: 'span 2' }}
          >
            <label className="tauze-label">
              <Tag size={14} /> Nome do Pasto{' '}
              <span style={{ color: 'var(--danger, #ef4444)' }}>*</span>
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: P-01 (Maternidade), Piquete 05..."
              value={formData.nome}
              onChange={(e) => setFormData({ ...formData, nome: e.target.value.toUpperCase() })}
              required
              style={fieldErrors.nome ? { borderColor: '#ef4444' } : undefined}
            />
            {fieldErrors.nome && (
              <p
                role="alert"
                style={{ margin: 0, fontSize: 11, fontWeight: 700, color: '#dc2626' }}
              >
                {fieldErrors.nome}
              </p>
            )}
          </div>

          {/* Área (ha) */}
          <div id="pasture-field-area" className="tauze-field-group">
            <label className="tauze-label">
              <Maximize size={14} /> Área (ha){' '}
              <span style={{ color: 'var(--danger, #ef4444)' }}>*</span>
            </label>
            <CampoNumero
              casas={2}
              className="tauze-input"
              placeholder="0,00"
              value={formData.area}
              onChange={(e) => setFormData({ ...formData, area: e.target.value })}
              required
              style={fieldErrors.area ? { borderColor: '#ef4444' } : undefined}
            />
            {fieldErrors.area && (
              <p
                role="alert"
                style={{ margin: 0, fontSize: 11, fontWeight: 700, color: '#dc2626' }}
              >
                {fieldErrors.area}
              </p>
            )}
          </div>

          {/* Capacidade UA/ha */}
          <div id="pasture-field-capacidade_ua" className="tauze-field-group">
            <label
              className="tauze-label"
              style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
            >
              <span>
                <Activity size={14} /> Capacidade (UA/ha)
              </span>
              {totalCapacity && (
                <span
                  style={{
                    padding: '2px 8px',
                    fontSize: '10px',
                    background: 'hsl(var(--brand)/0.1)',
                    color: 'hsl(var(--brand))',
                    borderRadius: '4px',
                    fontWeight: 700,
                  }}
                >
                  Suporta {totalCapacity} UA
                </span>
              )}
            </label>
            <CampoNumero
              casas={2}
              className="tauze-input"
              min="0.1"
              placeholder="1.0"
              value={formData.capacidade_ua}
              onChange={(e) => setFormData({ ...formData, capacidade_ua: e.target.value })}
              required
              style={fieldErrors.capacidade_ua ? { borderColor: '#ef4444' } : undefined}
            />
            {fieldErrors.capacidade_ua && (
              <p
                role="alert"
                style={{ margin: 0, fontSize: 11, fontWeight: 700, color: '#dc2626' }}
              >
                {fieldErrors.capacidade_ua}
              </p>
            )}
            {capacidadeSugerida !== null &&
              String(capacidadeSugerida) !== formData.capacidade_ua && (
                <p style={{ margin: '4px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                  Referência para {formData.tipo_capim}: {capacidadeSugerida} UA/ha nas águas (≈{' '}
                  {(capacidadeSugerida * FATOR_CAPACIDADE_SECA).toFixed(1)} na seca).{' '}
                  <button
                    type="button"
                    onClick={() =>
                      setFormData({ ...formData, capacidade_ua: String(capacidadeSugerida) })
                    }
                    style={{
                      background: 'none',
                      border: 'none',
                      padding: 0,
                      color: 'hsl(var(--brand))',
                      fontWeight: 700,
                      cursor: 'pointer',
                    }}
                  >
                    Usar
                  </button>
                </p>
              )}
          </div>

          {/* Coordenadas com validação */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <MapPin size={14} /> Coordenadas (Lat, Long)
            </label>
            <input
              className={`tauze-input ${coordsError ? 'input-error' : ''}`}
              type="text"
              placeholder="-15.7801, -47.9292"
              value={formData.coordenadas}
              onChange={(e) => handleCoordsChange(e.target.value)}
              style={coordsError ? { borderColor: '#ef4444' } : undefined}
            />
            {coordsError && (
              <p
                style={{
                  margin: '4px 0 0',
                  fontSize: '11px',
                  color: '#ef4444',
                  display: 'flex',
                  alignItems: 'center',
                  gap: 4,
                }}
              >
                <XCircle size={12} /> {coordsError}
              </p>
            )}
            {formData.coordenadas && !coordsError && (
              <p
                style={{
                  margin: '4px 0 0',
                  fontSize: '11px',
                  color: '#10b981',
                  display: 'flex',
                  alignItems: 'center',
                  gap: 4,
                }}
              >
                <CheckCircle size={12} /> Coordenadas válidas
              </p>
            )}
          </div>

          {/* Polígono (KML) */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <MapPin size={14} /> Contorno (arquivo KML)
            </label>
            <input
              className="tauze-input"
              type="file"
              accept=".kml,application/vnd.google-earth.kml+xml"
              onChange={(e) => {
                handleKmlFile(e.target.files?.[0]);
                e.target.value = '';
              }}
            />
            {formData.poligono && (
              <p style={{ margin: '4px 0 0', fontSize: 11, color: '#10b981' }}>
                <CheckCircle size={12} /> Polígono com {formData.poligono.length} pontos ({' '}
                {areaHectares(formData.poligono).toFixed(2)} ha){' '}
                <button
                  type="button"
                  onClick={() => setFormData({ ...formData, poligono: null })}
                  style={{
                    background: 'none',
                    border: 'none',
                    padding: 0,
                    color: '#ef4444',
                    cursor: 'pointer',
                  }}
                >
                  Remover
                </button>
              </p>
            )}
          </div>

          {/* Degradação */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Activity size={14} /> Degradação da Pastagem
            </label>
            <SearchableSelect
              value={formData.nivel_degradacao}
              onChange={(val: any) => setFormData({ ...formData, nivel_degradacao: val })}
              options={[
                { value: '', label: 'Não avaliada' },
                ...DEGRADACAO_NIVEIS.map((d) => ({
                  value: String(d.valor),
                  label: `${d.valor} — ${d.label}`,
                })),
              ]}
            />
          </div>

          {/* Custos */}
          <div className="tauze-field-group">
            <label className="tauze-label">Custo de Formação (R$/ha)</label>
            <CampoMoeda
              className="tauze-input"
              min="0"
              placeholder="0,00"
              value={formData.custo_formacao_ha}
              onChange={(e) => setFormData({ ...formData, custo_formacao_ha: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Custo de Manutenção (R$/ha/ano)</label>
            <CampoMoeda
              className="tauze-input"
              min="0"
              placeholder="0,00"
              value={formData.custo_manutencao_ha_ano}
              onChange={(e) =>
                setFormData({ ...formData, custo_manutencao_ha_ano: e.target.value })
              }
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Módulo de rotação (opcional)</label>
            <input
              className="tauze-input"
              placeholder="Ex.: Módulo 1 (piquetes que giram juntos)"
              value={formData.modulo}
              onChange={(e) => setFormData({ ...formData, modulo: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Altura de entrada do gado (cm)</label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              step="0.5"
              placeholder={alturaRef ? `Referência: ${alturaRef.entrada}` : ''}
              value={formData.altura_entrada_cm}
              onChange={(e) => setFormData({ ...formData, altura_entrada_cm: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Altura de saída do gado (cm)</label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              step="0.5"
              placeholder={alturaRef ? `Referência: ${alturaRef.saida}` : ''}
              value={formData.altura_saida_cm}
              onChange={(e) => setFormData({ ...formData, altura_saida_cm: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Prazo de ocupação (dias)</label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              value={formData.dias_ocupacao_alvo}
              onChange={(e) => setFormData({ ...formData, dias_ocupacao_alvo: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Descanso desejado (dias)</label>
            <input
              className="tauze-input"
              type="number"
              min="0"
              value={formData.dias_descanso_alvo}
              onChange={(e) => setFormData({ ...formData, dias_descanso_alvo: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label">Re-adubar a cada (dias)</label>
            <input
              className="tauze-input"
              type="number"
              min="7"
              max="1095"
              placeholder="Em branco = sem alerta"
              value={formData.intervalo_adubacao_dias}
              onChange={(e) =>
                setFormData({ ...formData, intervalo_adubacao_dias: e.target.value })
              }
            />
          </div>
        </div>
      </section>

      {/* ════════════════════════════════════════════════════════════════
          SEÇÃO 2 — PASTEJO E MANEJO FORRAGEIRO
      ════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Pastejo e Manejo Forrageiro</h4>
        </div>

        <div className="tauze-input-grid grid-col-3">
          {/* Tipo de Capim — SearchableSelect + creatable */}
          <div id="pasture-field-tipo_capim" className="tauze-field-group">
            <label className="tauze-label">
              <Trees size={14} /> Forrageira / Capim{' '}
              <span style={{ color: 'var(--danger, #ef4444)' }}>*</span>
            </label>
            <SearchableSelect
              value={formData.tipo_capim}
              onChange={(val: any) => setFormData({ ...formData, tipo_capim: val })}
              options={FORRAGEIRAS_OPTIONS}
              placeholder="Selecione ou digite..."
              creatable={true}
            />
            {fieldErrors.tipo_capim && (
              <p
                role="alert"
                style={{ margin: 0, fontSize: 11, fontWeight: 700, color: '#dc2626' }}
              >
                {fieldErrors.tipo_capim}
              </p>
            )}
          </div>

          {/* Sistema de Pastejo */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <GitBranch size={14} /> Sistema de Pastejo
            </label>
            <SearchableSelect
              value={formData.sistema_pastejo}
              onChange={(val: any) => setFormData({ ...formData, sistema_pastejo: val })}
              options={SISTEMAS_PASTEJO}
            />
          </div>

          {/* Data da Última Fertilização */}
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Última Fertilização
            </label>
            <DateInput
              className="tauze-input"
              type="date"
              value={formData.data_ultima_fertilizacao}
              onChange={(e: any) =>
                setFormData({ ...formData, data_ultima_fertilizacao: e.target.value })
              }
            />

            {/* Alerta de carência — 3 faixas (P1) */}
            {carenciaStatus === 'blocked' && (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: 8,
                  padding: '10px 12px',
                  background: '#fef2f2',
                  color: '#dc2626',
                  border: '1px solid #fecaca',
                  borderRadius: 10,
                  fontSize: 12,
                  fontWeight: 600,
                  marginTop: 8,
                }}
              >
                <XCircle size={16} style={{ flexShrink: 0, marginTop: 1 }} />
                <span>
                  <strong>
                    Carência Ativa ({quantos(daysSinceFertilization, 'dia', 'dias')}).
                  </strong>{' '}
                  Animais <u>não devem ser inseridos</u>
                  {concordar(
                    ` nesta área. Aguardar ${carenciaAdubacaoDias - daysSinceFertilization!} dia(s).`
                  )}
                </span>
              </div>
            )}
            {carenciaStatus === 'caution' && (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: 8,
                  padding: '10px 12px',
                  background: '#fffbeb',
                  color: '#d97706',
                  border: '1px solid #fde68a',
                  borderRadius: 10,
                  fontSize: 12,
                  fontWeight: 600,
                  marginTop: 8,
                }}
              >
                <AlertTriangle size={16} style={{ flexShrink: 0, marginTop: 1 }} />
                <span>
                  <strong>
                    Verifique laudos ({quantos(daysSinceFertilization, 'dia', 'dias')}).
                  </strong>{' '}
                  Verifique análises antes do retorno ao pastejo.
                </span>
              </div>
            )}
          </div>

          {/* Campos condicionais: Rotacionado */}
          {isRotacionado && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <RotateCcw size={14} /> Nº de Piquetes
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  min="2"
                  step="1"
                  placeholder="Ex: 8"
                  value={formData.num_piquetes}
                  onChange={(e) => setFormData({ ...formData, num_piquetes: e.target.value })}
                />
                <button
                  type="button"
                  className="glass-btn secondary"
                  style={{ marginTop: 6, fontSize: 11 }}
                  title="Calcula quantos piquetes o descanso desejado pede, pelos dias de ocupação"
                  onClick={() => {
                    const s = sugerirPiquetes({
                      areaHa: formData.area,
                      diasOcupacao: formData.dias_ocupacao || formData.dias_ocupacao_alvo,
                      diasDescanso: formData.dias_descanso || formData.dias_descanso_alvo,
                    });
                    if (!s) {
                      toast.error(
                        'Informe os dias de ocupação e o descanso desejado para calcular os piquetes.'
                      );
                      return;
                    }
                    setFormData({ ...formData, num_piquetes: String(s.piquetes) });
                    toast.success(
                      `${quantos(s.piquetes, 'piquete', 'piquetes')}${s.areaPorPiqueteHa ? ` de ${s.areaPorPiqueteHa} ha` : ''} dão ${quantos(s.descansoReal, 'dia', 'dias')} de descanso.`
                    );
                  }}
                >
                  Sugerir nº de piquetes
                </button>
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Clock size={14} /> Dias de Ocupação / Piquete
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  min="1"
                  step="1"
                  placeholder="Ex: 3"
                  value={formData.dias_ocupacao}
                  onChange={(e) => setFormData({ ...formData, dias_ocupacao: e.target.value })}
                />
              </div>

              <div className="tauze-field-group">
                <label
                  className="tauze-label"
                  style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
                >
                  <span>
                    <Clock size={14} /> Período de Descanso
                  </span>
                  {periodoDescansoCalculado !== null && (
                    <span
                      style={{
                        fontSize: 10,
                        padding: '2px 8px',
                        background: 'hsl(142 71% 45%/0.1)',
                        color: 'hsl(142 71% 35%)',
                        borderRadius: 4,
                        fontWeight: 700,
                      }}
                    >
                      Calc: {quantos(periodoDescansoCalculado, 'dia', 'dias')}
                    </span>
                  )}
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  min="1"
                  step="1"
                  placeholder={
                    periodoDescansoCalculado ? `${periodoDescansoCalculado} (calculado)` : 'Ex: 21'
                  }
                  value={formData.dias_descanso || (periodoDescansoCalculado?.toString() ?? '')}
                  onChange={(e) => setFormData({ ...formData, dias_descanso: e.target.value })}
                />
                {periodoDescansoCalculado !== null && (
                  <p
                    style={{
                      margin: '4px 0 0',
                      fontSize: 11,
                      color: 'hsl(142 71% 35%)',
                      display: 'flex',
                      alignItems: 'center',
                      gap: 4,
                    }}
                  >
                    <Info size={11} /> (Nº piquetes - 1) × dias de ocupação
                  </p>
                )}
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Calendar size={14} /> Início da Rotação (piquete 1)
                </label>
                <DateInput
                  className="tauze-input"
                  type="date"
                  value={formData.data_inicio_rotacao}
                  onChange={(e: any) =>
                    setFormData({ ...formData, data_inicio_rotacao: e.target.value })
                  }
                />
                <p style={{ margin: '4px 0 0', fontSize: 11, color: 'hsl(var(--text-muted))' }}>
                  {calendarioPreview
                    ? concordar(
                        `Hoje: piquete ${calendarioPreview.piqueteAtual} de ${calendarioPreview.totalPiquetes}; troca em ${calendarioPreview.diasParaTroca} dia(s).`
                      )
                    : 'Informe a data em que o gado entrou no piquete 1 para ver o calendário.'}
                </p>
              </div>
            </>
          )}

          {/* Campo condicional: Diferido */}
          {isDiferido && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Calendar size={14} /> Data de Diferimento
              </label>
              <DateInput
                className="tauze-input"
                type="date"
                value={formData.data_diferimento}
                onChange={(e: any) =>
                  setFormData({ ...formData, data_diferimento: e.target.value })
                }
              />
              <p
                style={{
                  margin: '4px 0 0',
                  fontSize: 11,
                  color: 'hsl(var(--text-muted))',
                  display: 'flex',
                  alignItems: 'center',
                  gap: 4,
                }}
              >
                <Info size={11} /> Data em que a área foi vedada para diferimento
              </p>
            </div>
          )}

          {/* Status da Área */}
          <div className="tauze-field-group" style={{ gridColumn: 'span 3' }}>
            <label className="tauze-label">
              <Tag size={14} /> Status da Área
            </label>
            <div
              className="tauze-form-radio-group"
              style={{ gridTemplateColumns: 'repeat(4, 1fr)' }}
            >
              <div
                className={`tauze-form-radio-item ${formData.status === PASTURE_STATUS.GRAZING ? 'active-grazing' : ''}`}
                onClick={() => setFormData({ ...formData, status: PASTURE_STATUS.GRAZING })}
              >
                <Trees size={16} />
                <span>Pastejo</span>
              </div>
              <div
                className={`tauze-form-radio-item ${formData.status === PASTURE_STATUS.RESTING ? 'active-resting' : ''}`}
                onClick={() => setFormData({ ...formData, status: PASTURE_STATUS.RESTING })}
              >
                <Calendar size={16} />
                <span>Descanso</span>
              </div>
              <div
                className={`tauze-form-radio-item ${formData.status === PASTURE_STATUS.DEGRADED ? 'active-degraded' : ''}`}
                onClick={() => setFormData({ ...formData, status: PASTURE_STATUS.DEGRADED })}
              >
                <Activity size={16} />
                <span>Degradado</span>
              </div>
              <div
                className={`tauze-form-radio-item ${formData.status === PASTURE_STATUS.RENOVATION ? 'active-renovation' : ''}`}
                onClick={() => setFormData({ ...formData, status: PASTURE_STATUS.RENOVATION })}
              >
                <Sprout size={16} />
                <span>Reforma</span>
              </div>
            </div>
            {needsAttention && formData.status === PASTURE_STATUS.GRAZING && (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'flex-start',
                  gap: 8,
                  padding: '10px 12px',
                  background: '#fffbeb',
                  color: '#d97706',
                  border: '1px solid #fde68a',
                  borderRadius: 10,
                  fontSize: 12,
                  fontWeight: 600,
                  marginTop: 8,
                }}
              >
                <AlertTriangle size={16} style={{ flexShrink: 0, marginTop: 1 }} />
                <span>
                  As condições atuais da área (cerca, infestação ou carência química) sugerem
                  alterar o status para <strong>Descanso</strong> ou <strong>Reforma</strong>.
                </span>
              </div>
            )}
          </div>
        </div>
      </section>

      {/* ════════════════════════════════════════════════════════════════
          SEÇÃO 3 — CARACTERÍSTICAS FÍSICAS
      ════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 03</div>
          <h4 className="tauze-section-title">Características da Área</h4>
        </div>

        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <MapPin size={14} /> Topografia
            </label>
            <SearchableSelect
              value={formData.topografia}
              onChange={(val: any) => setFormData({ ...formData, topografia: val })}
              options={[NAO_AVALIADO, ...TOPOGRAFIA_OPTIONS]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Layers size={14} /> Tipo de Solo
            </label>
            <SearchableSelect
              value={formData.tipo_solo}
              onChange={(val: any) => setFormData({ ...formData, tipo_solo: val })}
              options={[NAO_AVALIADO, ...TIPO_SOLO_OPTIONS]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Droplets size={14} /> Recurso Hídrico
            </label>
            <SearchableSelect
              value={formData.agua}
              onChange={(val: any) => setFormData({ ...formData, agua: val })}
              options={[NAO_AVALIADO, ...AGUA_OPTIONS]}
            />
          </div>
        </div>
      </section>

      {/* ════════════════════════════════════════════════════════════════
          SEÇÃO 4 — INFRAESTRUTURA E SAÚDE
      ════════════════════════════════════════════════════════════════ */}
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 04</div>
          <h4 className="tauze-section-title">Infraestrutura e Saúde da Área</h4>
        </div>

        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Shield size={14} /> Estado da Cerca
            </label>
            <SearchableSelect
              value={formData.estado_cerca}
              onChange={(val: any) => setFormData({ ...formData, estado_cerca: val })}
              options={[NAO_AVALIADO, ...ESTADO_CERCA_OPTIONS]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Sun size={14} /> Sombreamento
            </label>
            <SearchableSelect
              value={formData.sombreamento}
              onChange={(val: any) => setFormData({ ...formData, sombreamento: val })}
              options={[NAO_AVALIADO, ...SOMBREAMENTO_OPTIONS]}
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Flame size={14} /> Plantas Invasoras
            </label>
            <SearchableSelect
              value={formData.plantas_daninhas}
              onChange={(val: any) => setFormData({ ...formData, plantas_daninhas: val })}
              options={[NAO_AVALIADO, ...PLANTAS_DANINHAS_OPTIONS]}
            />
          </div>

          <div className="tauze-field-group" style={{ gridColumn: 'span 3' }}>
            <label className="tauze-label">
              <Tag size={14} /> Observações Técnicas
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              placeholder="Notas sobre degradação, pragas, histórico da área, necessidades de calagem..."
              value={formData.observacoes}
              onChange={(e) => setFormData({ ...formData, observacoes: e.target.value })}
              rows={3}
            />
          </div>
        </div>
      </section>

      {/* ════════════════════════════════════════════════════════════════
          SMART CARD — RESUMO AGRONÔMICO (usando CSS tokens)
      ════════════════════════════════════════════════════════════════ */}
      {formData.area && formData.capacidade_ua && (
        <div
          style={{
            marginTop: 8,
            padding: '18px 20px',
            borderRadius: 14,
            background:
              'linear-gradient(135deg, hsl(var(--brand)/0.07) 0%, hsl(var(--brand)/0.02) 100%)',
            border: '1px solid hsl(var(--brand)/0.15)',
          }}
        >
          {/* Header do card */}
          <div style={{ display: 'flex', alignItems: 'center', gap: 10, marginBottom: 12 }}>
            <div
              style={{
                background: 'hsl(var(--bg-card))',
                padding: 8,
                borderRadius: 10,
                color: 'hsl(var(--brand))',
                boxShadow: '0 4px 12px hsl(var(--brand)/0.15)',
              }}
            >
              <Lightbulb size={20} />
            </div>
            <h4
              style={{
                margin: 0,
                fontSize: 12,
                fontWeight: 800,
                color: 'hsl(var(--brand))',
              }}
            >
              Resumo Agronômico
            </h4>
          </div>

          {/* Métricas em grid */}
          <div
            className="pasture-summary-metrics"
            style={{
              display: 'grid',
              gridTemplateColumns: 'repeat(3, 1fr)',
              gap: 12,
              marginBottom: 12,
            }}
          >
            {/* UA Total */}
            <div
              style={{
                padding: '12px 14px',
                background: 'hsl(var(--bg-card))',
                borderRadius: 10,
                border: '1px solid hsl(var(--border))',
              }}
            >
              <p
                style={{
                  margin: 0,
                  fontSize: 10,
                  color: 'hsl(var(--text-muted))',
                  fontWeight: 700,
                }}
              >
                Capacidade Total
              </p>
              <p
                style={{
                  margin: '4px 0 0',
                  fontSize: 22,
                  fontWeight: 900,
                  color: 'hsl(142 71% 40%)',
                }}
              >
                {totalCapacity} <span style={{ fontSize: 12, fontWeight: 600 }}>UA</span>
              </p>
            </div>

            {/* Densidade */}
            <div
              style={{
                padding: '12px 14px',
                background: 'hsl(var(--bg-card))',
                borderRadius: 10,
                border: '1px solid hsl(var(--border))',
              }}
            >
              <p
                style={{
                  margin: 0,
                  fontSize: 10,
                  color: 'hsl(var(--text-muted))',
                  fontWeight: 700,
                }}
              >
                Lotação Máx.
              </p>
              <p
                style={{
                  margin: '4px 0 0',
                  fontSize: 22,
                  fontWeight: 900,
                  color: 'hsl(var(--brand))',
                }}
              >
                {capNum.toFixed(1)} <span style={{ fontSize: 12, fontWeight: 600 }}>UA/ha</span>
              </p>
            </div>

            {/* Pressão de Pastejo (apenas edição) ou Área */}
            {pressaoPastejo !== null ? (
              <div
                style={{
                  padding: '12px 14px',
                  background: 'hsl(var(--bg-card))',
                  borderRadius: 10,
                  border: `1px solid ${
                    pressaoNv === 'superlotada'
                      ? '#fecaca'
                      : pressaoNv === 'atencao'
                        ? '#fde68a'
                        : 'hsl(var(--border))'
                  }`,
                }}
              >
                <p
                  style={{
                    margin: 0,
                    fontSize: 10,
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 700,
                  }}
                >
                  Pressão de Pastejo
                </p>
                <p
                  style={{
                    margin: '4px 0 0',
                    fontSize: 22,
                    fontWeight: 900,
                    color:
                      pressaoNv === 'superlotada'
                        ? '#dc2626'
                        : pressaoNv === 'atencao'
                          ? '#d97706'
                          : '#10b981',
                  }}
                >
                  {pressaoPastejo}
                  <span style={{ fontSize: 12, fontWeight: 600 }}>%</span>
                </p>
                <p style={{ margin: '2px 0 0', fontSize: 10, color: 'hsl(var(--text-muted))' }}>
                  {pressaoNv === 'superlotada'
                    ? '🔴 Superlotada'
                    : pressaoNv === 'atencao'
                      ? '🟡 Pressão alta'
                      : pressaoNv === 'ideal'
                        ? '✅ Pressão ideal'
                        : '⚪ Subutilizada'}
                </p>
              </div>
            ) : (
              <div
                style={{
                  padding: '12px 14px',
                  background: 'hsl(var(--bg-card))',
                  borderRadius: 10,
                  border: '1px solid hsl(var(--border))',
                }}
              >
                <p
                  style={{
                    margin: 0,
                    fontSize: 10,
                    color: 'hsl(var(--text-muted))',
                    fontWeight: 700,
                  }}
                >
                  Área Total
                </p>
                <p
                  style={{
                    margin: '4px 0 0',
                    fontSize: 22,
                    fontWeight: 900,
                    color: 'hsl(217 91% 55%)',
                  }}
                >
                  {areaNum.toFixed(1)} <span style={{ fontSize: 12, fontWeight: 600 }}>ha</span>
                </p>
              </div>
            )}
          </div>

          {/* Texto narrativo */}
          <p style={{ margin: 0, fontSize: 13, lineHeight: 1.6, color: 'hsl(var(--text-main))' }}>
            {formData.nome?.trim() ? (
              <>
                O pasto <strong>{formData.nome.trim()}</strong>
              </>
            ) : (
              <>Este pasto</>
            )}
            {areaNum > 0 ? (
              <>
                {' '}
                possui <strong>{areaNum.toFixed(2)} hectares</strong>
              </>
            ) : (
              <> ainda não tem a área informada</>
            )}
            {formData.sistema_pastejo ? (
              <>
                {' '}
                e sistema de pastejo <strong>{formData.sistema_pastejo}</strong>
              </>
            ) : null}
            .{' '}
            {areaNum > 0 && capNum > 0 && totalCapacity ? (
              <>
                Com lotação máxima de {capNum} UA/ha, a área suporta fisicamente até{' '}
                <strong style={{ color: 'hsl(142 71% 40%)' }}>
                  {totalCapacity} Unidades Animais
                </strong>
                .{' '}
              </>
            ) : (
              <>
                Informe a área e a capacidade (UA/ha) para estimar quantos animais o pasto
                suporta.{' '}
              </>
            )}
            Status atual:{' '}
            <strong>
              {formData.status === PASTURE_STATUS.GRAZING
                ? 'Em Pastejo'
                : formData.status === PASTURE_STATUS.RESTING
                  ? 'Em Descanso'
                  : formData.status === PASTURE_STATUS.DEGRADED
                    ? 'Degradado'
                    : 'Em Reforma'}
            </strong>
            .
            {isRotacionado && periodoDescansoCalculado && (
              <>
                {' '}
                Rotação calculada:{' '}
                <strong>{quantos(periodoDescansoCalculado, 'dia', 'dias')} de descanso</strong> por
                piquete.
              </>
            )}
          </p>
        </div>
      )}
    </SidePanel>
  );
};
