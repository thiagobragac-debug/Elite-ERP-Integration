import { GrupoRecolhido, contarPreenchidos, useGruposRecolhidos } from './GrupoRecolhido';
import React, { useState, useEffect, useMemo } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';
import {
  Package,
  Tag,
  Hash,
  DollarSign,
  AlertTriangle,
  Layers,
  FileText,
  AlertCircle,
  Lock,
  Trash2,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { SearchableSelect } from './SearchableSelect';
import toast from 'react-hot-toast';
import { getTodayStr } from '../../utils/date';
import { CATEGORIAS_SEMEN } from '../../constants/livestock';
import './ProductForm.css';

import { useTenant } from '../../contexts/TenantContext';
import { supabase } from '../../lib/supabase';

const unidadesList = [
  { value: 'un', label: 'un (Unidade)' },
  { value: 'kg', label: 'kg (Quilograma)' },
  { value: 'ton', label: 'ton (Tonelada)' },
  { value: 'L', label: 'L (Litro)' },
  { value: 'ml', label: 'ml (Mililitro)' },
  { value: 'dose', label: 'dose (Dose)' },
  { value: 'saco', label: 'saco (Saco)' },
  { value: 'frasco', label: 'frasco (Frasco)' },
  { value: 'cx', label: 'cx (Caixa)' },
  { value: 'gal', label: 'gal (Galão)' },
  { value: 'm', label: 'm (Metro)' },
  { value: 'rolo', label: 'rolo (Rolo)' },
  { value: 'pc', label: 'pc (Peça)' },
];

interface ProductFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  hasHistory?: boolean;
  actionId?: number;
  /** Depósitos para lançar o estoque inicial (só no cadastro). */
  depositos?: { id: string; nome: string }[];
}

/** Categorias em que a rastreabilidade por lote e validade é regra (EST-06). */
const CATEGORIAS_COM_LOTE = /medicament|vacina|s[eê]men(?!t)|defensiv|horm[oô]n/i;
/** Categorias que abrem a seção de farmácia veterinária (EST-14). */
const CATEGORIAS_FARMACIA = /medicament|vacina|s[eê]men(?!t)|horm[oô]n|antibi|verm[ií]fug/i;

const CAMPOS_FARMACIA = [
  'carencia_abate_dias',
  'carencia_leite_dias',
  'carencias_via',
  'principio_ativo',
  'classe_terapeutica',
  'via_aplicacao',
  'dose_padrao',
  'dose_unidade',
  'registro_mapa',
  'fabricante',
  'armazenagem',
  'exige_receita',
  'proibido_lactacao',
  'exige_veterinario',
  'exige_receituario',
  'faixa_sexo',
  'faixa_idade_min_meses',
  'faixa_idade_max_meses',
  'nao_aplicar_prenhe',
  'conteudo_embalagem',
  'concentracao',
];
const CAMPOS_NUTRICAO = [
  'ms_pct',
  'pb_pct_ms',
  'ndt_pct_ms',
  'fdn_pct_ms',
  'volumoso',
  'peso_unitario_kg',
];
const CAMPOS_ESTOQUE = [
  'controla_lote',
  'ponto_pedido',
  'estoque_maximo',
  'lote_compra',
  'prazo_reposicao_dias',
  'localizacao',
  'pf_minimo',
  'pf_ponto_pedido',
  'pf_maximo',
];
const CAMPOS_FISCAL = [
  'ncm',
  'cest',
  'origem_mercadoria',
  'cst_icms',
  'cst_ibs_cbs',
  'c_class_trib',
  'reforma_enquadramento',
];
const CAMPOS_MAIS = ['subcategoria_id', 'marca', 'codigo', 'ean', 'descricao'];

export const ProductForm: React.FC<ProductFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  hasHistory = false,
  actionId,
  depositos = [],
}) => {
  const { tenant, activeTenantId, activeFarm } = useTenant();
  const [categories, setCategories] = useState<
    { id: string; nome: string; tipo_item?: string; parent_id?: string | null }[]
  >([]);
  const [ncms, setNcms] = useState<{ value: string; label: string }[]>([]);

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `product_form_${activeTenantId}`,
    initialState: {
      nome: '',
      categoria: '',
      categoria_id: '',
      subcategoria_id: '',
      unidade: 'un',
      peso_unitario_kg: '',
      ms_pct: '',
      pb_pct_ms: '',
      ndt_pct_ms: '',
      fdn_pct_ms: '',
      volumoso: false,
      estoque_minimo: '0',
      estoque_maximo: '',
      ponto_pedido: '',
      lote_compra: '',
      prazo_reposicao_dias: '',
      controla_lote: false,
      pf_minimo: '',
      pf_ponto_pedido: '',
      pf_maximo: '',
      estoque_atual: '0',
      deposito_inicial_id: '',
      lote_inicial: '',
      validade_inicial: '',
      custo_medio: '0',
      custo_padrao: '0',
      carencia_abate_dias: '0',
      carencia_leite_dias: '0',
      exige_veterinario: false,
      faixa_sexo: '',
      faixa_idade_min_meses: '',
      faixa_idade_max_meses: '',
      nao_aplicar_prenhe: false,
      exige_receituario: false,
      conteudo_embalagem: '',
      unidade_conteudo: '',
      concentracao: '',
      unidade_concentracao: '',
      descricao: '',
      ean: '',
      ncm: '',
      cest: '',
      origem_mercadoria: '0',
      cst_icms: '',
      cst_ibs_cbs: '',
      c_class_trib: '',
      reforma_enquadramento: '',
      marca: '',
      localizacao: '',
      is_purchasable: true,
      is_sellable: false,
      is_storable: true,
      is_active: true,
      tipo: 'produto',
      embalagens: [] as { id?: string; descricao: string; fator: number }[],
      codigo: '',
      principio_ativo: '',
      raca_semen: '',
      classe_terapeutica: '',
      via_aplicacao: '',
      dose_padrao: '',
      dose_unidade: '',
      registro_mapa: '',
      fabricante: '',
      armazenagem: '',
      exige_receita: false,
      proibido_lactacao: false,
      carencias_via: {} as Record<string, { abate?: string | number }>,
      tipo_combustivel: '',
      categoria_mercado: '',
      codigo_servico_lc116: '',
      codigo_tributacao_nacional: '',
      cnae_associado: '',
    },
    isOpen,
    isEditMode: !!initialData,
  });

  const [loading, setLoading] = useState(false);

  // Só o essencial fica à vista; vacina e remédio já abrem a carência e a dose (V-09)
  const ehFarmacia = CATEGORIAS_FARMACIA.test(formData.categoria || '');
  const grupos = useGruposRecolhidos([
    // na edição, remédio já cadastrado (mesmo fora da categoria) abre com os dados à vista
    ...(ehFarmacia || (initialData && contarPreenchidos(formData, CAMPOS_FARMACIA) > 0)
      ? ['farmacia']
      : []),
    'semen',
    ...(formData.controla_lote && !ehFarmacia ? ['estoque'] : []),
  ]);

  // Sêmen informa a raça do touro doador, tirada da mesma lista do cadastro de animais.
  const [racas, setRacas] = useState<string[]>([]);
  const ehSemen = formData.tipo === 'produto' && CATEGORIAS_SEMEN.test(formData.categoria || '');
  useEffect(() => {
    if (!isOpen || !ehSemen || !activeTenantId) {
      return;
    }
    let vivo = true;
    supabase
      .from('categorias_sistema')
      .select('nome')
      .eq('tenant_id', activeTenantId)
      .eq('modulo', 'racas')
      .eq('is_active', true)
      .order('nome')
      .then(({ data }) => {
        if (vivo) {
          setRacas((data || []).map((r: { nome: string }) => r.nome));
        }
      });
    return () => {
      vivo = false;
    };
  }, [isOpen, ehSemen, activeTenantId]);

  // Derived State (Capital Imobilizado)
  // No cadastro novo o estoque inicial entra pelo custo padrão; na edição vale o custo médio real.
  const totalValue = useMemo(() => {
    const custo = initialData ? formData.custo_medio : formData.custo_padrao;
    return (parseFloat(formData.estoque_atual || '0') || 0) * (parseFloat(custo || '0') || 0);
  }, [formData.estoque_atual, formData.custo_medio, formData.custo_padrao, initialData]);

  // Derived State (Defensive Alert)
  const isDefensive = useMemo(() => {
    // FIXME: This should ideally check a flag like `exige_receituario` on the category object
    // returned by the backend, rather than string matching. Keeping it functional for now
    // but moved to a more explicit check pattern.
    const term = (formData.categoria || formData.nome).toLowerCase();
    return (
      term.includes('defensivo') ||
      term.includes('agrotóxico') ||
      term.includes('inseticida') ||
      term.includes('herbicida') ||
      term.includes('fungicida')
    );
  }, [formData.categoria, formData.nome]);

  // Filtered Categories based on item type
  const filteredCategories = useMemo(() => {
    return categories
      .filter(
        (c) =>
          (!c.tipo_item || c.tipo_item === 'ambos' || c.tipo_item === formData.tipo) && !c.parent_id
      )
      .map((c) => ({ value: c.id, label: c.nome }));
  }, [categories, formData.tipo]);

  // Filtered Subcategories based on selected category
  const filteredSubcategories = useMemo(() => {
    if (!formData.categoria_id) {
      return [];
    }
    return categories
      .filter((c) => c.parent_id === formData.categoria_id)
      .map((c) => ({ value: c.id, label: c.nome }));
  }, [categories, formData.categoria_id]);

  const fetchCategories = async () => {
    if (!tenant) {
      return;
    }
    try {
      const fetchPromise = supabase
        .from('categorias_sistema')
        .select('id, nome, tipo_item, parent_id')
        .eq('tenant_id', tenant.id)
        .eq('modulo', 'estoque')
        .eq('is_active', true)
        .order('nome');

      const timeoutPromise = new Promise((_, reject) => {
        setTimeout(() => reject(new Error('Timeout')), 3000);
      });

      const result = (await Promise.race([fetchPromise, timeoutPromise])) as any;
      const { data, error } = result;

      if (error) {
        throw error;
      }

      if (data && data.length > 0) {
        setCategories(data);
      } else {
        throw new Error('No data');
      }
    } catch (error) {
      console.warn('[ProductForm] Category fetch fallback:', error);
      toast.error('Erro ao carregar categorias.');
    }
  };

  const handleCategoriaChange = async (val: string) => {
    const isKnown = categories.find((c) => c.id === val || c.nome === val);
    if (isKnown) {
      setFormData({
        ...formData,
        categoria_id: isKnown.id,
        categoria: isKnown.nome,
        subcategoria_id: '',
        // Vacina, medicamento, sêmen, defensivo e hormônio pedem lote e validade: sugere marcado
        // (só em cadastro novo; o usuário pode desmarcar).
        controla_lote:
          !initialData && CATEGORIAS_COM_LOTE.test(isKnown.nome) ? true : formData.controla_lote,
      });
    } else if (val && val.trim().length > 0) {
      setFormData({ ...formData, categoria_id: '', categoria: val, subcategoria_id: '' });
      if (tenant) {
        try {
          const { data, error } = await supabase
            .from('categorias_sistema')
            .insert({
              tenant_id: tenant.id,
              modulo: 'estoque',
              // "geral" aparece em todos os carrinhos de consumo; sem isso o insumo da categoria
              // nova não era encontrado na Sanidade, na Nutrição nem na Frota.
              modulo_vinculado: 'geral',
              nome: val.trim(),
              is_active: true,
              tipo_item: formData.tipo,
            })
            .select()
            .single();
          if (data) {
            fetchCategories();
            setFormData((prev) => ({
              ...prev,
              categoria_id: String(data.id),
              subcategoria_id: '',
            }));
          }
        } catch (e) {
          console.error('[ProductForm] Erro ao criar categoria', e);
        }
      }
    } else {
      setFormData({ ...formData, categoria_id: '', categoria: '', subcategoria_id: '' });
    }
  };

  useEffect(() => {
    if (!isOpen) {
      return;
    }

    const fetchNcms = async () => {
      if (!tenant) {
        return;
      }
      try {
        const fetchPromise = supabase
          .from('estoque_ncms')
          .select('codigo, descricao')
          .eq('tenant_id', tenant.id)
          .eq('is_active', true)
          .order('codigo');

        const timeoutPromise = new Promise((_, reject) => {
          setTimeout(() => reject(new Error('Timeout')), 3000);
        });

        const result = (await Promise.race([fetchPromise, timeoutPromise])) as any;
        const { data, error } = result;

        if (error) {
          throw error;
        }

        // Catálogo vazio não é falha: o campo continua utilizável e nada precisa de aviso.
        setNcms(
          (data || []).map((d: any) => ({ value: d.codigo, label: `${d.codigo} - ${d.descricao}` }))
        );
      } catch (error) {
        console.warn('[ProductForm] NCM fetch error:', error);
        toast.error('Erro ao carregar NCMs.');
      }
    };

    queueMicrotask(() => {
      fetchCategories();
      fetchNcms();
    });
  }, [tenant, isOpen, actionId]);

  useEffect(() => {
    if (initialData) {
      setFormData({
        nome: initialData.nome || '',
        categoria_id: initialData.categoria_id || '',
        categoria: initialData.categoria || '',
        subcategoria_id: initialData.subcategoria_id || '',
        unidade: initialData.unidade || 'un',
        peso_unitario_kg: initialData.peso_unitario_kg?.toString() || '',
        ms_pct: initialData.ms_pct?.toString() || '',
        pb_pct_ms: initialData.pb_pct_ms?.toString() || '',
        ndt_pct_ms: initialData.ndt_pct_ms?.toString() || '',
        fdn_pct_ms: initialData.fdn_pct_ms?.toString() || '',
        volumoso: initialData.volumoso === true,
        estoque_minimo: initialData.estoque_minimo?.toString() || '0',
        estoque_maximo: initialData.estoque_maximo?.toString() || '',
        ponto_pedido: initialData.ponto_pedido?.toString() || '',
        lote_compra: initialData.lote_compra?.toString() || '',
        prazo_reposicao_dias: initialData.prazo_reposicao_dias?.toString() || '',
        controla_lote: !!initialData.controla_lote,
        pf_minimo: initialData.limites_fazenda?.estoque_minimo?.toString() || '',
        pf_ponto_pedido: initialData.limites_fazenda?.ponto_pedido?.toString() || '',
        pf_maximo: initialData.limites_fazenda?.estoque_maximo?.toString() || '',
        estoque_atual: initialData.estoque_atual?.toString() || '0',
        deposito_inicial_id: '',
        lote_inicial: '',
        validade_inicial: '',
        custo_medio: initialData.custo_medio?.toString() || '0',
        custo_padrao:
          initialData.custo_padrao?.toString() || initialData.preco_custo?.toString() || '0',
        carencia_abate_dias: initialData.carencia_abate_dias?.toString() || '0',
        carencia_leite_dias: initialData.carencia_leite_dias?.toString() || '0',
        exige_veterinario: !!initialData.exige_veterinario,
        faixa_sexo: initialData.faixa_sexo || '',
        faixa_idade_min_meses: initialData.faixa_idade_min_meses?.toString() ?? '',
        faixa_idade_max_meses: initialData.faixa_idade_max_meses?.toString() ?? '',
        nao_aplicar_prenhe: !!initialData.nao_aplicar_prenhe,
        exige_receituario: !!initialData.exige_receituario,
        conteudo_embalagem: initialData.conteudo_embalagem?.toString() || '',
        unidade_conteudo: initialData.unidade_conteudo || '',
        concentracao: initialData.concentracao?.toString() || '',
        unidade_concentracao: initialData.unidade_concentracao || '',
        descricao: initialData.descricao || '',
        ean: initialData.ean || '',
        ncm: initialData.ncm || '',
        cest: initialData.cest || '',
        origem_mercadoria: initialData.origem_mercadoria || '0',
        cst_icms: initialData.cst_icms || '',
        cst_ibs_cbs: initialData.cst_ibs_cbs || '',
        c_class_trib: initialData.c_class_trib || '',
        reforma_enquadramento: initialData.reforma_enquadramento || '',
        marca: initialData.marca || '',
        localizacao: initialData.localizacao || '',
        is_purchasable:
          initialData.is_purchasable !== undefined ? initialData.is_purchasable : true,
        is_sellable: initialData.is_sellable !== undefined ? initialData.is_sellable : false,
        is_storable: initialData.is_storable !== undefined ? initialData.is_storable : true,
        is_active: initialData.is_active !== undefined ? initialData.is_active : true,
        tipo: initialData.tipo || 'produto',
        embalagens:
          (initialData.embalagens as { id?: string; descricao: string; fator: number }[]) || [],
        codigo: initialData.codigo || '',
        principio_ativo: initialData.principio_ativo || '',
        raca_semen: initialData.raca_semen || '',
        classe_terapeutica: initialData.classe_terapeutica || '',
        via_aplicacao: initialData.via_aplicacao || '',
        dose_padrao: initialData.dose_padrao?.toString() || '',
        dose_unidade: initialData.dose_unidade || '',
        registro_mapa: initialData.registro_mapa || '',
        fabricante: initialData.fabricante || '',
        armazenagem: initialData.armazenagem || '',
        exige_receita: !!initialData.exige_receita,
        proibido_lactacao: !!initialData.proibido_lactacao,
        carencias_via: initialData.carencias_via ?? {},
        tipo_combustivel: initialData.tipo_combustivel || '',
        categoria_mercado: initialData.categoria_mercado || '',
        codigo_servico_lc116: initialData.codigo_servico_lc116 || '',
        codigo_tributacao_nacional: initialData.codigo_tributacao_nacional || '',
        cnae_associado: initialData.cnae_associado || '',
      });
    }
  }, [initialData, isOpen, actionId]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    // O botão Salvar do painel não dispara a validação nativa do formulário (required/min):
    // sem estas checagens o item era gravado sem nome e com valores negativos.
    if (!formData.nome.trim()) {
      toast.error(
        formData.tipo === 'servico' ? 'Informe o nome do serviço.' : 'Informe o nome do item.'
      );
      return;
    }
    const numero = (v: string) => parseFloat(v || '0') || 0;
    if (numero(formData.estoque_minimo) < 0 || numero(formData.custo_padrao) < 0) {
      toast.error('Estoque mínimo e custo padrão não podem ser negativos.');
      return;
    }
    {
      const min = numero(formData.estoque_minimo);
      const pp = formData.ponto_pedido === '' ? null : numero(formData.ponto_pedido);
      const max = formData.estoque_maximo === '' ? null : numero(formData.estoque_maximo);
      if ((pp !== null && pp < min) || (max !== null && max < (pp ?? min))) {
        grupos.abrir('estoque');
        toast.error('Os limites precisam seguir a ordem: mínimo ≤ ponto de pedido ≤ máximo.');
        return;
      }
      if (formData.lote_compra !== '' && numero(formData.lote_compra) <= 0) {
        grupos.abrir('estoque');
        toast.error('O múltiplo de compra deve ser maior que zero (ou deixe em branco).');
        return;
      }
    }
    if (numero(formData.carencia_abate_dias) < 0 || numero(formData.carencia_leite_dias) < 0) {
      grupos.abrir('farmacia');
      toast.error('A carência não pode ser negativa.');
      return;
    }
    if (formData.tipo !== 'servico') {
      const confere = (v: string, re: RegExp) => !v || re.test(v);
      if (!confere(String(formData.cst_icms || ''), /^\d{2,3}$/)) {
        grupos.abrir('fiscal');
        toast.error('CST/CSOSN do ICMS deve ter 2 ou 3 dígitos.');
        return;
      }
      if (!confere(String(formData.cst_ibs_cbs || ''), /^\d{3}$/)) {
        grupos.abrir('fiscal');
        toast.error('CST de IBS/CBS deve ter 3 dígitos.');
        return;
      }
      if (!confere(String(formData.c_class_trib || ''), /^\d{6}$/)) {
        grupos.abrir('fiscal');
        toast.error('cClassTrib deve ter 6 dígitos.');
        return;
      }
    }
    {
      // EST-15: embalagem precisa de descrição e fator maior que zero, sem repetir a descrição, e a
      // unidade-base não pode ter fator diferente de 1.
      const vistas = new Set<string>();
      for (const emb of formData.embalagens || []) {
        const desc = String(emb.descricao || '')
          .trim()
          .toLowerCase();
        if (!desc || !(Number(emb.fator) > 0)) {
          grupos.abrir('embalagens');
          toast.error('Toda embalagem precisa de uma unidade e de um fator maior que zero.');
          return;
        }
        if (vistas.has(desc)) {
          grupos.abrir('embalagens');
          toast.error(`A embalagem "${emb.descricao}" está repetida.`);
          return;
        }
        vistas.add(desc);
        if (
          desc ===
            String(formData.unidade || '')
              .trim()
              .toLowerCase() &&
          Number(emb.fator) !== 1
        ) {
          grupos.abrir('embalagens');
          toast.error('A embalagem igual à unidade-base só pode ter fator 1.');
          return;
        }
      }
    }
    const estoqueInicial =
      !initialData && formData.tipo !== 'servico' && formData.is_storable
        ? numero(formData.estoque_atual)
        : 0;
    if (estoqueInicial < 0) {
      toast.error('O estoque inicial não pode ser negativo.');
      return;
    }
    if (estoqueInicial > 0 && !formData.deposito_inicial_id) {
      toast.error('Informe o depósito do estoque inicial.');
      return;
    }
    if (estoqueInicial > 0 && !(numero(formData.custo_padrao) > 0)) {
      toast.error('Informe o custo padrão: o estoque inicial entra por esse valor unitário.');
      return;
    }
    if (
      estoqueInicial > 0 &&
      formData.controla_lote &&
      (!String(formData.lote_inicial || '').trim() || !formData.validade_inicial)
    ) {
      toast.error('Este item controla lote: informe o lote e a validade do estoque inicial.');
      return;
    }
    if (
      estoqueInicial > 0 &&
      formData.validade_inicial &&
      formData.validade_inicial < getTodayStr()
    ) {
      toast.error('A validade informada para o estoque inicial já passou.');
      return;
    }
    setLoading(true);
    try {
      await onSubmit(formData);
      clearDraft();
    } finally {
      setLoading(false);
    }
  };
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
      title={initialData ? 'Editar Produto' : 'Novo Insumo / Produto'}
      subtitle="Cadastre um item no seu estoque."
      icon={Package}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Salvar Item'}
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <h4 className="tauze-section-title">O essencial</h4>
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="produto-nome">
              <Package size={14} />{' '}
              {formData.tipo === 'servico' ? 'Nome do Serviço' : 'Nome do Item'}
            </label>
            <input
              id="produto-nome"
              className="tauze-input"
              type="text"
              placeholder={
                formData.tipo === 'servico'
                  ? 'Ex: Mão de Obra, Consultoria, Frete...'
                  : 'Ex: Milho, NPK, Ivermectina...'
              }
              value={formData.nome}
              onChange={(e) => setFormData({ ...formData, nome: e.target.value.toUpperCase() })}
              required
            />
          </div>

          <div className="tauze-field-group">
            <label
              className="tauze-label"
              style={{ display: 'flex', alignItems: 'center', gap: '4px' }}
            >
              <Layers size={14} /> Tipo do Item
            </label>
            <div className="product-form-type-switcher">
              <label
                className={`type-switcher-btn produto ${formData.tipo === 'produto' ? 'active' : ''}`}
              >
                <input
                  type="radio"
                  name="tipo_item"
                  checked={formData.tipo === 'produto'}
                  onChange={() => setFormData({ ...formData, tipo: 'produto', is_storable: true })}
                />
                <span>Insumo / Produto</span>
              </label>
              <label
                className={`type-switcher-btn servico ${formData.tipo === 'servico' ? 'active' : ''}`}
              >
                <input
                  type="radio"
                  name="tipo_item"
                  checked={formData.tipo === 'servico'}
                  onChange={() => setFormData({ ...formData, tipo: 'servico', is_storable: false })}
                />
                <span>Serviço</span>
              </label>
            </div>
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Tag size={14} /> Categoria
            </label>
            <SearchableSelect
              value={formData.categoria_id || formData.categoria}
              onChange={handleCategoriaChange}
              creatable={true}
              placeholder="Selecione ou digite nova..."
              options={filteredCategories}
            />
          </div>

          {formData.tipo === 'produto' && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Layers size={14} /> Unidade
              </label>
              <SearchableSelect
                value={formData.unidade}
                onChange={(val: any) => setFormData({ ...formData, unidade: val })}
                options={unidadesList}
                disabled={hasHistory}
              />
              {hasHistory && (
                <span style={{ fontSize: '10px', color: '#f59e0b', fontWeight: 700 }}>
                  <Lock size={10} /> Unidade bloqueada: o produto já tem movimentações.
                </span>
              )}
              {!hasHistory &&
                String(formData.unidade || '').toLowerCase() === 'un' &&
                !formData.peso_unitario_kg &&
                /ra[cç][aã]o|suplement|sal mineral|silagem|farelo|milho|n[uú]cleo|nutri/i.test(
                  String(formData.categoria || '')
                ) && (
                  <span style={{ fontSize: '10px', color: '#f59e0b', fontWeight: 700 }}>
                    Insumo de nutrição em "un" sem peso por unidade: escolha kg ou informe o peso de
                    cada unidade, senão a dieta e o trato não calculam.
                  </span>
                )}
            </div>
          )}

          {formData.tipo === 'produto' && (
            <>
              <div className="tauze-field-group">
                <div
                  style={{ display: 'flex', justifyContent: 'space-between', alignItems: 'center' }}
                >
                  <label className="tauze-label">
                    <Hash size={14} /> {initialData ? 'Estoque atual' : 'Estoque inicial'}
                  </label>
                  {!!initialData && (
                    <span
                      style={{
                        fontSize: '9px',
                        color: '#f59e0b',
                        display: 'flex',
                        alignItems: 'center',
                        gap: '2px',
                        fontWeight: 800,
                      }}
                    >
                      <Lock size={10} /> Só por movimentação
                    </span>
                  )}
                </div>
                <input
                  className="tauze-input"
                  type="number"
                  step="0.01"
                  placeholder="0.00"
                  value={formData.estoque_atual}
                  onChange={(e) => setFormData({ ...formData, estoque_atual: e.target.value })}
                  required
                  min="0"
                  disabled={!!initialData}
                  style={{
                    cursor: initialData ? 'not-allowed' : 'text',
                    opacity: initialData ? 0.7 : 1,
                    background: initialData ? 'hsl(var(--bg-main))' : undefined,
                  }}
                />
                {!!initialData && (
                  <span style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                    O saldo muda por Movimentações ou Inventário.
                  </span>
                )}
              </div>
              {!initialData && parseFloat(formData.estoque_atual || '0') > 0 && (
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <Layers size={14} /> Depósito do estoque inicial
                  </label>
                  <SearchableSelect
                    value={formData.deposito_inicial_id || ''}
                    onChange={(val: any) => setFormData({ ...formData, deposito_inicial_id: val })}
                    options={depositos.map((d) => ({ value: d.id, label: d.nome }))}
                    placeholder="Selecione o depósito..."
                  />
                </div>
              )}
              {!initialData && parseFloat(formData.estoque_atual || '0') > 0 && (
                <>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Hash size={14} /> Lote do estoque inicial
                      {formData.controla_lote ? '' : ' (opcional)'}
                    </label>
                    <input
                      className="tauze-input"
                      type="text"
                      placeholder="Ex: L123"
                      value={formData.lote_inicial}
                      onChange={(e) => setFormData({ ...formData, lote_inicial: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <AlertTriangle size={14} /> Validade do lote
                      {formData.controla_lote ? '' : ' (opcional)'}
                    </label>
                    <input
                      className="tauze-input"
                      type="date"
                      min={getTodayStr()}
                      value={formData.validade_inicial}
                      onChange={(e) =>
                        setFormData({ ...formData, validade_inicial: e.target.value })
                      }
                    />
                  </div>
                </>
              )}
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="produto-minimo">
                  <AlertTriangle size={14} /> Estoque mínimo
                </label>
                <input
                  id="produto-minimo"
                  className="tauze-input"
                  type="number"
                  step="0.01"
                  placeholder="0.00"
                  value={formData.estoque_minimo}
                  onChange={(e) => setFormData({ ...formData, estoque_minimo: e.target.value })}
                  required
                  min="0"
                />
              </div>
            </>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="produto-custo">
              <DollarSign size={14} />{' '}
              {formData.tipo === 'servico' ? 'Custo Padrão do Serviço (R$)' : 'Custo Padrão (R$)'}
            </label>
            <input
              id="produto-custo"
              className="tauze-input"
              type="number"
              step="0.01"
              placeholder="0.00"
              value={formData.custo_padrao}
              onChange={(e) => setFormData({ ...formData, custo_padrao: e.target.value })}
              min="0"
            />
            <span
              style={{
                fontSize: '11px',
                color: 'hsl(var(--text-muted))',
                marginTop: '4px',
                display: 'block',
              }}
            >
              {!initialData && parseFloat(formData.estoque_atual || '0') > 0
                ? 'Obrigatório: o estoque inicial entra no estoque por este valor unitário'
                : 'Referência de custo quando não há compra via NF registrada'}
            </span>
          </div>
        </div>
      </section>
      {isDefensive && (
        <div className="defensive-alert">
          <AlertCircle size={20} style={{ marginTop: '2px', flexShrink: 0 }} />
          <div>
            <h4>Alerta de Defensivo Agrícola</h4>
            <p>
              Este item é classificado como defensivo. O consumo deste produto na lavoura exigirá o
              registro do Receituário Agronômico, e seu descarte obedecerá as regras da logística
              reversa.
            </p>
          </div>
        </div>
      )}
      {ehSemen && (
        <GrupoRecolhido
          titulo="Raça do touro"
          ajuda="Passa para a cria nascida deste sêmen"
          preenchidos={contarPreenchidos(formData, ['raca_semen'])}
          {...grupos.grupo('semen')}
        >
          <div className="tauze-input-grid grid-col-2">
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="produto-raca-semen">
                Raça do touro doador
              </label>
              <SearchableSelect
                value={formData.raca_semen || ''}
                onChange={(v) => setFormData({ ...formData, raca_semen: v })}
                options={[
                  { value: '', label: 'Não informada' },
                  ...Array.from(new Set([formData.raca_semen, ...racas].filter(Boolean))).map(
                    (r) => ({ value: String(r), label: String(r) })
                  ),
                ]}
              />
              <small style={{ color: 'hsl(var(--text-muted))' }}>
                A cria nascida deste sêmen recebe a raça cruzada (ou a do pai) sem precisar
                confirmar. Sem a raça, o cadastro da cria fica marcado "raça a confirmar".
              </small>
            </div>
          </div>
        </GrupoRecolhido>
      )}
      {formData.tipo === 'produto' && (
        <>
          <GrupoRecolhido
            titulo="Farmácia e carência"
            ajuda="Carência, dose, via, receita e faixa de aplicação"
            preenchidos={contarPreenchidos(formData, CAMPOS_FARMACIA)}
            {...grupos.grupo('farmacia')}
          >
            <div data-testid="produto-farmacia-sanidade">
              <div className="tauze-input-grid grid-col-2">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <AlertCircle size={14} /> Carência de abate
                  </label>
                  <div style={{ position: 'relative', display: 'flex', alignItems: 'center' }}>
                    <input
                      className="tauze-input input-with-suffix"
                      type="number"
                      placeholder="Ex: 0"
                      value={formData.carencia_abate_dias}
                      onChange={(e) =>
                        setFormData({ ...formData, carencia_abate_dias: e.target.value })
                      }
                    />
                    <span className="input-suffix">dias</span>
                  </div>
                </div>

                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <AlertCircle size={14} /> Carência do leite
                  </label>
                  <div style={{ position: 'relative', display: 'flex', alignItems: 'center' }}>
                    <input
                      className="tauze-input input-with-suffix"
                      type="number"
                      placeholder="Ex: 0"
                      value={formData.carencia_leite_dias}
                      onChange={(e) =>
                        setFormData({ ...formData, carencia_leite_dias: e.target.value })
                      }
                    />
                    <span className="input-suffix">dias</span>
                  </div>
                </div>
              </div>
              {ehFarmacia && (
                <div className="tauze-input-grid grid-col-3">
                  <div className="tauze-field-group">
                    <label className="tauze-label">Princípio ativo</label>
                    <input
                      className="tauze-input"
                      type="text"
                      placeholder="Ex: ivermectina"
                      value={formData.principio_ativo}
                      onChange={(e) =>
                        setFormData({ ...formData, principio_ativo: e.target.value })
                      }
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">Classe terapêutica</label>
                    <input
                      className="tauze-input"
                      type="text"
                      placeholder="Ex: antiparasitário"
                      value={formData.classe_terapeutica}
                      onChange={(e) =>
                        setFormData({ ...formData, classe_terapeutica: e.target.value })
                      }
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">Via de aplicação</label>
                    <select
                      className="tauze-input"
                      value={formData.via_aplicacao}
                      onChange={(e) => setFormData({ ...formData, via_aplicacao: e.target.value })}
                    >
                      <option value="">—</option>
                      <option value="SC">Subcutânea (SC)</option>
                      <option value="IM">Intramuscular (IM)</option>
                      <option value="IV">Intravenosa (IV)</option>
                      <option value="VO">Oral (VO)</option>
                      <option value="TOP">Tópica / pour-on</option>
                      <option value="INT">Intramamária / intrauterina</option>
                    </select>
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">Dose padrão</label>
                    <input
                      className="tauze-input"
                      type="number"
                      min="0"
                      step="any"
                      placeholder="Ex: 1"
                      value={formData.dose_padrao}
                      onChange={(e) => setFormData({ ...formData, dose_padrao: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">Unidade da dose</label>
                    <input
                      className="tauze-input"
                      type="text"
                      placeholder="Ex: ml/50 kg, ml/animal"
                      value={formData.dose_unidade}
                      onChange={(e) => setFormData({ ...formData, dose_unidade: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">Registro no MAPA</label>
                    <input
                      className="tauze-input"
                      type="text"
                      value={formData.registro_mapa}
                      onChange={(e) => setFormData({ ...formData, registro_mapa: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">Fabricante</label>
                    <input
                      className="tauze-input"
                      type="text"
                      value={formData.fabricante}
                      onChange={(e) => setFormData({ ...formData, fabricante: e.target.value })}
                    />
                  </div>
                  <div className="tauze-field-group">
                    <label className="tauze-label">Armazenagem</label>
                    <select
                      className="tauze-input"
                      value={formData.armazenagem}
                      onChange={(e) => setFormData({ ...formData, armazenagem: e.target.value })}
                    >
                      <option value="">—</option>
                      <option value="ambiente">Ambiente</option>
                      <option value="refrigerado">Refrigerado (2–8 °C)</option>
                      <option value="congelado">Congelado</option>
                    </select>
                  </div>
                  <label
                    className="tauze-label"
                    style={{ display: 'flex', alignItems: 'center', gap: 8 }}
                  >
                    <input
                      type="checkbox"
                      checked={!!formData.exige_receita}
                      onChange={(e) =>
                        setFormData({ ...formData, exige_receita: e.target.checked })
                      }
                    />
                    Exige receita veterinária
                  </label>
                </div>
              )}
              <div className="tauze-input-grid ">
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    Carência de abate por via (se maior que a geral)
                  </label>
                  <div
                    style={{ display: 'grid', gridTemplateColumns: 'repeat(5, 1fr)', gap: '6px' }}
                  >
                    {['IM', 'SC', 'IV', 'ORAL', 'TOPICO'].map((via) => (
                      <input
                        key={via}
                        className="tauze-input"
                        type="number"
                        min={0}
                        aria-label={`Carência de abate pela via ${via}`}
                        placeholder={via}
                        value={formData.carencias_via?.[via]?.abate ?? ''}
                        onChange={(e) =>
                          setFormData({
                            ...formData,
                            carencias_via: {
                              ...formData.carencias_via,
                              [via]: { abate: e.target.value },
                            },
                          })
                        }
                      />
                    ))}
                  </div>
                  <label className="tauze-label">
                    <input
                      type="checkbox"
                      checked={!!formData.proibido_lactacao}
                      onChange={(e) =>
                        setFormData({ ...formData, proibido_lactacao: e.target.checked })
                      }
                    />{' '}
                    Não usar em vaca em lactação
                  </label>
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <input
                      type="checkbox"
                      checked={!!formData.exige_veterinario}
                      onChange={(e) =>
                        setFormData({ ...formData, exige_veterinario: e.target.checked })
                      }
                    />{' '}
                    Exige veterinário responsável
                  </label>
                  <label className="tauze-label">
                    <input
                      type="checkbox"
                      checked={!!formData.exige_receituario}
                      onChange={(e) =>
                        setFormData({ ...formData, exige_receituario: e.target.checked })
                      }
                    />{' '}
                    Exige receituário veterinário
                  </label>
                  <span className="tauze-field-hint">
                    O manejo sanitário só é gravado com o veterinário/receituário informados.
                  </span>
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">Faixa de aplicação (opcional)</label>
                  <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: '6px' }}>
                    <select
                      className="tauze-input"
                      aria-label="Sexo permitido"
                      value={formData.faixa_sexo}
                      onChange={(e) => setFormData({ ...formData, faixa_sexo: e.target.value })}
                    >
                      <option value="">Qualquer sexo</option>
                      <option value="F">Só fêmeas</option>
                      <option value="M">Só machos</option>
                    </select>
                    <input
                      className="tauze-input"
                      type="number"
                      min="0"
                      placeholder="Idade mín. (meses)"
                      aria-label="Idade mínima em meses"
                      value={formData.faixa_idade_min_meses}
                      onChange={(e) =>
                        setFormData({ ...formData, faixa_idade_min_meses: e.target.value })
                      }
                    />
                    <input
                      className="tauze-input"
                      type="number"
                      min="0"
                      placeholder="Idade máx. (meses)"
                      aria-label="Idade máxima em meses"
                      value={formData.faixa_idade_max_meses}
                      onChange={(e) =>
                        setFormData({ ...formData, faixa_idade_max_meses: e.target.value })
                      }
                    />
                  </div>
                  <label className="tauze-label">
                    <input
                      type="checkbox"
                      checked={!!formData.nao_aplicar_prenhe}
                      onChange={(e) =>
                        setFormData({ ...formData, nao_aplicar_prenhe: e.target.checked })
                      }
                    />{' '}
                    Não aplicar em fêmea prenha
                  </label>
                  <span className="tauze-field-hint">
                    Ex.: brucelose B19 só em fêmeas de 3 a 8 meses. O manejo avisa os animais fora
                    da faixa e só grava com confirmação.
                  </span>
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">Conteúdo da embalagem</label>
                  <div style={{ display: 'flex', gap: '6px' }}>
                    <input
                      className="tauze-input"
                      type="number"
                      min="0"
                      placeholder="Ex: 50"
                      value={formData.conteudo_embalagem}
                      onChange={(e) =>
                        setFormData({ ...formData, conteudo_embalagem: e.target.value })
                      }
                    />
                    <input
                      className="tauze-input"
                      placeholder="ml ou dose"
                      value={formData.unidade_conteudo}
                      onChange={(e) =>
                        setFormData({ ...formData, unidade_conteudo: e.target.value })
                      }
                    />
                  </div>
                </div>
                <div className="tauze-field-group">
                  <label className="tauze-label">Concentração</label>
                  <div style={{ display: 'flex', gap: '6px' }}>
                    <input
                      className="tauze-input"
                      type="number"
                      min="0"
                      placeholder="Ex: 200"
                      value={formData.concentracao}
                      onChange={(e) => setFormData({ ...formData, concentracao: e.target.value })}
                    />
                    <input
                      className="tauze-input"
                      placeholder="UI/ml, mg/ml"
                      value={formData.unidade_concentracao}
                      onChange={(e) =>
                        setFormData({ ...formData, unidade_concentracao: e.target.value })
                      }
                    />
                  </div>
                  <span className="tauze-field-hint">
                    Permite lançar a dose em UI/mg e baixar o estoque em ml (ex.: 300 UI ÷ 200
                    UI/ml).
                  </span>
                </div>
              </div>
            </div>
          </GrupoRecolhido>

          <GrupoRecolhido
            titulo="Nutrição"
            ajuda="Composição e peso por unidade, para dieta e trato"
            preenchidos={contarPreenchidos(formData, CAMPOS_NUTRICAO)}
            {...grupos.grupo('nutricao')}
          >
            <div className="tauze-input-grid grid-col-2">
              {(formData.tipo as string) !== 'servico' && (
                <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
                  <label className="tauze-label">
                    <Layers size={14} /> Composição nutricional (opcional, para dietas)
                  </label>
                  <div
                    style={{ display: 'grid', gridTemplateColumns: 'repeat(3, 1fr)', gap: '8px' }}
                  >
                    {(
                      [
                        ['ms_pct', 'MS (% da matéria natural)', 'Ex: 88'],
                        ['pb_pct_ms', 'PB (% da MS)', 'Ex: 9'],
                        ['ndt_pct_ms', 'NDT (% da MS)', 'Ex: 85'],
                        ['fdn_pct_ms', 'FDN (% da MS)', 'Ex: 12'],
                      ] as const
                    ).map(([campo, rotulo, exemplo]) => (
                      <label key={campo} style={{ fontSize: '11px' }}>
                        {rotulo}
                        <input
                          type="number"
                          className="tauze-input"
                          placeholder={exemplo}
                          aria-label={rotulo}
                          min="0"
                          max="100"
                          step="0.1"
                          value={(formData as any)[campo]}
                          onChange={(e) => setFormData({ ...formData, [campo]: e.target.value })}
                        />
                      </label>
                    ))}
                  </div>
                  <label style={{ fontSize: '12px', display: 'flex', gap: 6, marginTop: 6 }}>
                    <input
                      type="checkbox"
                      checked={!!(formData as any).volumoso}
                      onChange={(e) => setFormData({ ...formData, volumoso: e.target.checked })}
                    />
                    É volumoso (silagem, feno, capim)
                  </label>
                  <span style={{ fontSize: '10px', color: 'var(--text-muted)' }}>
                    Com a MS de todos os ingredientes, a dieta calcula sozinha a MS, a PB e o NDT.
                  </span>
                </div>
              )}
              {!['kg', 'ton', 'g'].includes(String(formData.unidade).toLowerCase()) &&
                (formData.tipo as string) !== 'servico' && (
                  <div className="tauze-field-group">
                    <label className="tauze-label">
                      <Layers size={14} /> Peso por {formData.unidade} (kg)
                    </label>
                    <input
                      type="number"
                      className="tauze-input"
                      placeholder="Ex: 25"
                      value={formData.peso_unitario_kg}
                      onChange={(e) =>
                        setFormData({ ...formData, peso_unitario_kg: e.target.value })
                      }
                      min="0"
                      step="0.001"
                    />
                    <span style={{ fontSize: '10px', color: 'var(--text-muted)' }}>
                      Opcional. Necessário para usar este insumo em dieta e trato: o sistema
                      converte os kg do trato em {formData.unidade} do estoque.
                    </span>
                  </div>
                )}
            </div>
          </GrupoRecolhido>

          <GrupoRecolhido
            titulo="Estoque avançado"
            ajuda="Lote e validade, ponto de pedido, máximo, local"
            preenchidos={contarPreenchidos(formData, CAMPOS_ESTOQUE)}
            {...grupos.grupo('estoque')}
          >
            <div className="tauze-input-grid grid-col-3">
              <div className="tauze-field-group" style={{ gridColumn: '1 / -1' }}>
                <label
                  className="erp-rule-item"
                  style={{ display: 'flex', alignItems: 'center', gap: 8 }}
                >
                  <input
                    type="checkbox"
                    checked={!!formData.controla_lote}
                    disabled={hasHistory && !!formData.controla_lote}
                    onChange={(e) => setFormData({ ...formData, controla_lote: e.target.checked })}
                  />
                  <span style={{ fontWeight: 700 }}>Controla lote e validade</span>
                  {hasHistory && formData.controla_lote && (
                    <span style={{ fontSize: '10px', color: '#f59e0b', fontWeight: 700 }}>
                      <Lock size={10} /> Já tem movimentações: não pode ser desligado.
                    </span>
                  )}
                </label>
                <span style={{ fontSize: 11, color: '#64748b' }}>
                  Marque para vacina, medicamento, sêmen e defensivo: toda entrada passa a exigir
                  lote e validade.
                </span>
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <AlertTriangle size={14} /> Ponto de pedido
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  step="0.01"
                  min="0"
                  placeholder="Igual ao mínimo"
                  value={formData.ponto_pedido}
                  onChange={(e) => setFormData({ ...formData, ponto_pedido: e.target.value })}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Package size={14} /> Estoque máximo
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  step="0.01"
                  min="0"
                  placeholder="Repor até aqui"
                  value={formData.estoque_maximo}
                  onChange={(e) => setFormData({ ...formData, estoque_maximo: e.target.value })}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Layers size={14} /> Comprar em múltiplos de
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  step="0.01"
                  min="0"
                  placeholder="Ex: caixa com 50"
                  value={formData.lote_compra}
                  onChange={(e) => setFormData({ ...formData, lote_compra: e.target.value })}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Prazo de entrega (dias)
                </label>
                <input
                  className="tauze-input"
                  type="number"
                  step="1"
                  min="0"
                  placeholder="Opcional"
                  value={formData.prazo_reposicao_dias}
                  onChange={(e) =>
                    setFormData({ ...formData, prazo_reposicao_dias: e.target.value })
                  }
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Layers size={14} /> Localização (Almoxarifado)
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="Prateleira A, Galpão 01..."
                  value={formData.localizacao}
                  onChange={(e) => setFormData({ ...formData, localizacao: e.target.value })}
                />
              </div>

              {formData.tipo === 'produto' && (
                <div className="tauze-field-group">
                  <label className="tauze-label">
                    <DollarSign size={14} /> Capital Imobilizado (R$)
                  </label>
                  <div className="tauze-input capital-box">
                    {totalValue.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
                  </div>
                </div>
              )}

              {initialData && activeFarm && (
                <div
                  className="tauze-field-group"
                  style={{
                    gridColumn: '1 / -1',
                    border: '1px dashed #cbd5e1',
                    borderRadius: 8,
                    padding: 12,
                  }}
                >
                  <span style={{ fontWeight: 700, fontSize: 12 }}>
                    Limites só da fazenda {activeFarm.name} (opcional)
                  </span>
                  <div style={{ display: 'flex', gap: 8, flexWrap: 'wrap', marginTop: 6 }}>
                    {(
                      [
                        ['pf_minimo', 'Mínimo'],
                        ['pf_ponto_pedido', 'Ponto de pedido'],
                        ['pf_maximo', 'Máximo'],
                      ] as const
                    ).map(([campo, rotulo]) => (
                      <input
                        key={campo}
                        className="tauze-input"
                        style={{ flex: '1 1 140px' }}
                        type="number"
                        min="0"
                        step="0.01"
                        placeholder={rotulo}
                        title={rotulo}
                        value={(formData as any)[campo]}
                        onChange={(e) => setFormData({ ...formData, [campo]: e.target.value })}
                      />
                    ))}
                  </div>
                  <span style={{ fontSize: 11, color: '#64748b' }}>
                    Em branco vale o limite do item. Cada fazenda pode ter o seu.
                  </span>
                </div>
              )}
            </div>
          </GrupoRecolhido>

          <GrupoRecolhido
            titulo="Embalagens de compra"
            ajuda="Ex.: saco de 25 kg, caixa com 50"
            preenchidos={contarPreenchidos(formData, ['embalagens'])}
            {...grupos.grupo('embalagens')}
          >
            <div className="tauze-field-group">
              <p style={{ fontSize: '12px', color: 'var(--text-muted)', marginBottom: '8px' }}>
                Cadastre embalagens maiores para facilitar a entrada na Nota Fiscal. O estoque será
                sempre controlado em <b>{formData.unidade}</b>.
              </p>
              <div className="tauze-input-grid grid-col-2 packaging-list">
                {(formData.embalagens || []).map((emb, index) => (
                  <div key={index} className="packaging-item">
                    <div className="packaging-box">
                      <span className="qty">1</span>
                      <select
                        className="packaging-select"
                        value={emb.descricao}
                        onChange={(e) => {
                          const newEmb = [...(formData.embalagens || [])];
                          newEmb[index].descricao = e.target.value;
                          setFormData({ ...formData, embalagens: newEmb });
                        }}
                      >
                        <option value="" disabled>
                          Selecione...
                        </option>
                        {unidadesList.map((u) => (
                          <option key={u.value} value={u.value}>
                            {u.label}
                          </option>
                        ))}
                      </select>
                    </div>

                    <span className="packaging-equals">=</span>

                    <div className="packaging-box">
                      <input
                        type="number"
                        placeholder="Ex: 1000"
                        className="packaging-input"
                        value={emb.fator}
                        onChange={(e) => {
                          const newEmb = [...(formData.embalagens || [])];
                          newEmb[index].fator = Number(e.target.value);
                          setFormData({ ...formData, embalagens: newEmb });
                        }}
                      />
                      <span className="packaging-unit">{formData.unidade}</span>
                    </div>
                    <button
                      type="button"
                      className="glass-btn danger"
                      style={{ padding: '6px', flexShrink: 0 }}
                      onClick={() => {
                        const newEmb = (formData.embalagens || []).filter((_, i) => i !== index);
                        setFormData({ ...formData, embalagens: newEmb });
                      }}
                    >
                      <Trash2 size={14} />
                    </button>
                  </div>
                ))}
              </div>
              <button
                type="button"
                className="glass-btn secondary"
                style={{ width: 'fit-content', marginTop: '8px' }}
                onClick={() =>
                  setFormData({
                    ...formData,
                    embalagens: [...(formData.embalagens || []), { descricao: '', fator: 1 }],
                  })
                }
              >
                + Adicionar Embalagem
              </button>
            </div>
          </GrupoRecolhido>

          <GrupoRecolhido
            titulo="Combustível e mercado"
            ajuda="Diesel, Arla, óleo; milho e ração nos indicadores"
            preenchidos={contarPreenchidos(formData, ['tipo_combustivel', 'categoria_mercado'])}
            {...grupos.grupo('frota')}
          >
            <div className="tauze-input-grid grid-col-2">
              <div className="tauze-field-group">
                <label className="tauze-label">Combustível ou fluido da Frota</label>
                <select
                  className="tauze-input"
                  value={formData.tipo_combustivel}
                  onChange={(e) => setFormData({ ...formData, tipo_combustivel: e.target.value })}
                >
                  <option value="">
                    Não é combustível (ou deixar o sistema deduzir pelo nome)
                  </option>
                  <option value="DIESEL">Diesel</option>
                  <option value="DIESEL_S10">Diesel S10</option>
                  <option value="DIESEL_S500">Diesel S500</option>
                  <option value="GASOLINA">Gasolina</option>
                  <option value="ETANOL">Etanol</option>
                  <option value="ARLA">Arla 32</option>
                  <option value="LUBRIFICANTE">Óleo lubrificante</option>
                </select>
                <span className="tauze-field-hint">
                  No abastecimento, Arla e lubrificante não entram na média de consumo, e o
                  combustível é conferido com o cadastro da máquina.
                </span>
              </div>
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="categoria-mercado">
                  Categoria para o Mercado
                </label>
                <select
                  id="categoria-mercado"
                  className="tauze-input"
                  value={formData.categoria_mercado}
                  onChange={(e) => setFormData({ ...formData, categoria_mercado: e.target.value })}
                >
                  <option value="">Deduzir pelo nome</option>
                  <option value="MILHO_GRAO">Milho em grão</option>
                  <option value="RACAO">Ração</option>
                  <option value="OUTRO">Não entra nos indicadores</option>
                </select>
              </div>
            </div>
          </GrupoRecolhido>

          <GrupoRecolhido
            titulo="Fiscal"
            ajuda="NCM, CEST, origem e tributação"
            preenchidos={contarPreenchidos(formData, CAMPOS_FISCAL)}
            {...grupos.grupo('fiscal')}
          >
            <div className="tauze-input-grid grid-col-3">
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> NCM
                </label>
                <SearchableSelect
                  options={ncms}
                  value={formData.ncm}
                  onChange={(val: any) => setFormData({ ...formData, ncm: val })}
                  placeholder="Selecione um NCM..."
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> CEST
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="Ex: 01.001.00"
                  value={formData.cest}
                  onChange={(e) => setFormData({ ...formData, cest: e.target.value })}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Package size={14} /> Origem da Mercadoria
                </label>
                <select
                  className="tauze-input"
                  value={formData.origem_mercadoria}
                  onChange={(e) => setFormData({ ...formData, origem_mercadoria: e.target.value })}
                >
                  <option value="0">0 - Nacional</option>
                  <option value="1">1 - Estrangeira (Import. Direta)</option>
                  <option value="2">2 - Estrangeira (Mercado Interno)</option>
                  <option value="3">3 - Nacional (Conteúdo &gt; 40%)</option>
                  <option value="4">4 - Nacional (Processo Básico)</option>
                  <option value="5">5 - Nacional (Conteúdo &lt;= 40%)</option>
                  <option value="6">6 - Estrangeira (CAMEX Direta)</option>
                  <option value="7">7 - Estrangeira (CAMEX Interno)</option>
                  <option value="8">8 - Nacional (Conteúdo &gt; 70%)</option>
                </select>
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> CST / CSOSN (ICMS)
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  inputMode="numeric"
                  maxLength={3}
                  placeholder="Ex: 00, 40 ou 102"
                  value={formData.cst_icms}
                  onChange={(e) =>
                    setFormData({ ...formData, cst_icms: e.target.value.replace(/\D/g, '') })
                  }
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> CST IBS/CBS (reforma)
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  inputMode="numeric"
                  maxLength={3}
                  placeholder="3 dígitos, ex: 000"
                  value={formData.cst_ibs_cbs}
                  onChange={(e) =>
                    setFormData({ ...formData, cst_ibs_cbs: e.target.value.replace(/\D/g, '') })
                  }
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> cClassTrib (reforma)
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  inputMode="numeric"
                  maxLength={6}
                  placeholder="6 dígitos, ex: 000001"
                  value={formData.c_class_trib}
                  onChange={(e) =>
                    setFormData({ ...formData, c_class_trib: e.target.value.replace(/\D/g, '') })
                  }
                />
                <label className="tauze-label" style={{ marginTop: 10 }}>
                  <Hash size={14} /> Enquadramento na reforma (LC 214/2025)
                </label>
                <select
                  className="tauze-input"
                  value={formData.reforma_enquadramento}
                  onChange={(e) =>
                    setFormData({ ...formData, reforma_enquadramento: e.target.value })
                  }
                >
                  <option value="">Não definido (confirmar com o contador)</option>
                  <option value="padrao">Alíquota padrão</option>
                  <option value="insumo_agropecuario">Insumo agropecuário (redução de 60%)</option>
                  <option value="reducao_60">Outra redução de 60%</option>
                  <option value="cesta_basica">Cesta básica nacional (alíquota zero)</option>
                  <option value="isento">Isento / imune</option>
                </select>
                {!formData.c_class_trib && !formData.cst_ibs_cbs && (
                  <small style={{ color: 'hsl(var(--text-muted))', fontSize: 11 }}>
                    Sem classificação IBS/CBS: confirme com o contador (tabela oficial de cClassTrib
                    por NCM).
                  </small>
                )}
              </div>
            </div>
          </GrupoRecolhido>
        </>
      )}
      {formData.tipo === 'servico' && (
        <GrupoRecolhido
          titulo="Fiscal"
          ajuda="Código do serviço, tributação e CNAE"
          preenchidos={contarPreenchidos(formData, [
            'codigo_servico_lc116',
            'codigo_tributacao_nacional',
            'cnae_associado',
          ])}
          {...grupos.grupo('fiscal')}
        >
          <div className="tauze-input-grid grid-col-3">
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Hash size={14} /> Código de Serviço (LC 116)
              </label>
              <input
                className="tauze-input"
                type="text"
                placeholder="Ex: 07.02, 17.05..."
                value={formData.codigo_servico_lc116}
                onChange={(e) => setFormData({ ...formData, codigo_servico_lc116: e.target.value })}
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Hash size={14} /> Código de Tributação Nacional
              </label>
              <input
                className="tauze-input"
                type="text"
                placeholder="Ex: 07.02.01..."
                value={formData.codigo_tributacao_nacional}
                onChange={(e) =>
                  setFormData({ ...formData, codigo_tributacao_nacional: e.target.value })
                }
              />
            </div>

            <div className="tauze-field-group">
              <label className="tauze-label">
                <Hash size={14} /> CNAE Associado
              </label>
              <input
                className="tauze-input"
                type="text"
                placeholder="Ex: 0161-0/03..."
                value={formData.cnae_associado}
                onChange={(e) => setFormData({ ...formData, cnae_associado: e.target.value })}
              />
            </div>
          </div>
        </GrupoRecolhido>
      )}
      <GrupoRecolhido
        titulo="Uso e observações"
        ajuda="Subcategoria, marca, códigos, compra e venda, situação"
        preenchidos={contarPreenchidos(formData, CAMPOS_MAIS)}
        {...grupos.grupo('mais')}
      >
        <div className="tauze-input-grid grid-col-3">
          <div className="tauze-field-group animate-slide-up">
            <label className="tauze-label">
              <Tag size={14} /> Subcategoria (Opcional)
            </label>
            <SearchableSelect
              value={formData.subcategoria_id}
              onChange={(val) => setFormData({ ...formData, subcategoria_id: val })}
              creatable={false}
              placeholder={
                formData.categoria_id
                  ? 'Selecione a subcategoria...'
                  : 'Selecione uma Categoria primeiro...'
              }
              options={filteredSubcategories}
              disabled={!formData.categoria_id}
            />
          </div>

          {formData.tipo === 'produto' && (
            <div className="tauze-field-group animate-slide-up">
              <label className="tauze-label">
                <Tag size={14} /> Marca / Fabricante
              </label>
              <input
                className="tauze-input"
                type="text"
                placeholder="Ex: Bunge, Syngenta..."
                value={formData.marca}
                onChange={(e) => setFormData({ ...formData, marca: e.target.value })}
              />
            </div>
          )}

          {formData.tipo === 'produto' && (
            <>
              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Código interno
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="Ex: MED-001"
                  value={formData.codigo}
                  onChange={(e) => setFormData({ ...formData, codigo: e.target.value })}
                />
              </div>

              <div className="tauze-field-group">
                <label className="tauze-label">
                  <Hash size={14} /> Código de Barras
                </label>
                <input
                  className="tauze-input"
                  type="text"
                  placeholder="789..."
                  value={formData.ean}
                  onChange={(e) => setFormData({ ...formData, ean: e.target.value })}
                />
              </div>
            </>
          )}

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Tag size={14} />{' '}
              {formData.tipo === 'servico' ? 'Status do Serviço' : 'Status do Insumo'}
            </label>
            <SearchableSelect
              value={formData.is_active ? 'ativo' : 'inativo'}
              onChange={(val: any) => setFormData({ ...formData, is_active: val === 'ativo' })}
              options={[
                { value: 'ativo', label: 'Ativo (Visível no sistema)' },
                { value: 'inativo', label: 'Inativo (Oculto)' },
              ]}
            />
          </div>
        </div>
        <div className="tauze-input-grid grid-col-3">
          <label className="erp-rule-item">
            <input
              type="checkbox"
              className="erp-rule-checkbox"
              checked={formData.is_purchasable}
              onChange={(e) => setFormData({ ...formData, is_purchasable: e.target.checked })}
            />
            <div className="erp-rule-text">
              <span className="erp-rule-title">Pode ser comprado</span>
              <span className="erp-rule-subtitle">Aparece em Compras</span>
            </div>
          </label>

          <label className="erp-rule-item">
            <input
              type="checkbox"
              className="erp-rule-checkbox"
              checked={formData.is_sellable}
              onChange={(e) => setFormData({ ...formData, is_sellable: e.target.checked })}
            />
            <div className="erp-rule-text">
              <span className="erp-rule-title">Pode ser vendido</span>
              <span className="erp-rule-subtitle">Aparece em Vendas</span>
            </div>
          </label>

          {formData.tipo === 'produto' ? (
            <label className={`erp-rule-item ${hasHistory ? 'disabled' : ''}`}>
              <input
                type="checkbox"
                className="erp-rule-checkbox"
                checked={formData.is_storable}
                onChange={(e) => setFormData({ ...formData, is_storable: e.target.checked })}
                disabled={hasHistory}
              />
              <div className="erp-rule-text">
                <span className="erp-rule-title">
                  Controla saldo em estoque
                  {hasHistory && <Lock size={12} style={{ color: '#f59e0b' }} />}
                </span>
                <span className="erp-rule-subtitle">Entradas e saídas ficam registradas</span>
                {hasHistory && (
                  <span className="erp-rule-lock-msg">
                    <Lock size={10} style={{ marginTop: '2px' }} /> Bloqueado. Item já possui
                    movimentações. Para mudar, inative este e crie um novo.
                  </span>
                )}
              </div>
            </label>
          ) : (
            <div className="erp-rule-item disabled-dashed">
              <Lock size={16} style={{ color: 'hsl(var(--text-muted))' }} />
              <div className="erp-rule-text">
                <span className="erp-rule-title" style={{ color: 'hsl(var(--text-muted))' }}>
                  Estoque Físico (Desabilitado)
                </span>
                <span className="erp-rule-subtitle">Serviço não estocável</span>
              </div>
            </div>
          )}
        </div>
        <div className="tauze-input-grid grid-col-1">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Descrição / Notas
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              style={{ minHeight: '80px' }}
              placeholder={
                formData.tipo === 'servico'
                  ? 'Informações adicionais sobre o serviço...'
                  : 'Informações adicionais sobre o produto...'
              }
              value={formData.descricao}
              onChange={(e) => setFormData({ ...formData, descricao: e.target.value })}
              rows={2}
            />
          </div>
        </div>
      </GrupoRecolhido>
    </SidePanel>
  );
};
