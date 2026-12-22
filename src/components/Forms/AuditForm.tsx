import React, { useState, useEffect } from 'react';
import { useFormDraft } from '../../hooks/useFormDraft';

import {
  ClipboardCheck,
  Calendar,
  User,
  Layers,
  Search,
  AlertTriangle,
  ArrowRight,
  RefreshCcw,
  Building2,
  FileText,
  EyeOff,
} from 'lucide-react';
import { SidePanel } from '../Layout/SidePanel';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useFarmFilter } from '../../hooks/useFarmFilter';
import toast from 'react-hot-toast';
import { SearchableSelect } from './SearchableSelect';
import { CATEGORIA_TODOS_OS_ITENS } from '../../utils/inventarioCategorias';
import { ConsumptionCart } from './ConsumptionCart';
import { hojeBrasilia } from '../../utils/date';

interface AuditFormProps {
  isOpen: boolean;
  onClose: () => void;
  onSubmit: (data: any) => void;
  initialData?: any;
  actionId?: number;
  /** Depósito já escolhido ao abrir pela contagem rotativa. */
  depositoInicial?: string | null;
}

// Data local (YYYY-MM-DD) calculada fora do render para manter a pureza
const todayLocalISO = () => hojeBrasilia();

export const AuditForm: React.FC<AuditFormProps> = ({
  isOpen,
  onClose,
  onSubmit,
  initialData,
  actionId,
  depositoInicial,
}) => {
  const { activeFarm, activeTenantId } = useTenant();
  const { applyFarmFilter } = useFarmFilter();

  const [warehouses, setWarehouses] = useState<any[]>([]);
  // Categorias do próprio cadastro de produtos. Antes a lista era fixa ("Veterinária
  // (Medicamentos)", "Insumos (Sementes/Adubos)"...) e não batia com nenhuma categoria real:
  // a contagem abria vazia e o inventário era concluído com 100% sem contar nada.
  const [categorias, setCategorias] = useState<string[]>([]);

  const INITIAL_FORM = {
    title: '',
    date: todayLocalISO(),
    responsible: '',
    category: CATEGORIA_TODOS_OS_ITENS,
    description: '',
    deposito_id: '',
    motivo: 'Rotina Mensal',
    ajuste_automatico: true,
    contagem_cega: false,
    travar_deposito: true,
  };

  const { formData, setFormData, clearDraft } = useFormDraft({
    key: `audit_form_${activeTenantId}`,
    initialState: INITIAL_FORM,
    isOpen,
    isEditMode: !!initialData,
  });

  const [items, setItems] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  // Contagem cíclica: curva ABC do depósito escolhido (A todo mês, B a cada 3 meses, C a cada 6).
  const [abc, setAbc] = useState<{ nome: string; classification: string }[]>([]);

  useEffect(() => {
    if (
      !isOpen ||
      !activeTenantId ||
      !formData.deposito_id ||
      formData.motivo !== 'Rotina Mensal'
    ) {
      queueMicrotask(() => setAbc([]));
      return;
    }
    let ativo = true;
    supabase
      .rpc('get_abc_curve', {
        p_tenant_id: activeTenantId,
        p_warehouse_id: formData.deposito_id,
        p_fazenda_id: null,
      })
      .then(({ data, error }) => {
        if (ativo) {
          setAbc(error ? [] : ((data || []) as { nome: string; classification: string }[]));
        }
      });
    return () => {
      ativo = false;
    };
  }, [isOpen, activeTenantId, formData.deposito_id, formData.motivo]);

  const fetchWarehouses = async () => {
    let query = supabase
      .from('depositos')
      .select('id, nome')
      .eq('tenant_id', activeTenantId)
      .is('deleted_at', null)
      .neq('status', 'inativo');
    query = applyFarmFilter(query);
    const { data } = await query;
    if (data) {
      setWarehouses(data);
    }
  };

  const fetchCategorias = async () => {
    const { data, error } = await supabase
      .from('categorias_sistema')
      .select('nome, parent_id')
      .eq('tenant_id', activeTenantId)
      .eq('modulo', 'estoque')
      .eq('is_active', true)
      .order('nome');
    if (error) {
      console.error('[AuditForm] Erro ao carregar categorias:', error);
      return;
    }
    const nomes = (data || []).filter((c: any) => !c.parent_id).map((c: any) => c.nome as string);
    setCategorias(Array.from(new Set(nomes)));
  };

  useEffect(() => {
    // Antes havia `if (!actionId) return;`, mas nenhum chamador passa actionId:
    // a lista de depósitos nunca carregava e "Depósito Alvo" ficava vazio.
    if (isOpen && activeFarm && activeTenantId) {
      queueMicrotask(() => {
        fetchWarehouses();
        fetchCategorias();
      });
    }
  }, [isOpen, activeFarm, activeTenantId]);

  useEffect(() => {
    if (!isOpen || !initialData) {
      return;
    }

    setFormData({
      title: initialData.titulo || '',
      // a coluna é `data`; ler `data_contagem` (inexistente) trocava a data para hoje ao editar
      date: initialData.data || todayLocalISO(),
      responsible: initialData.responsavel || '',
      category: initialData.categoria || CATEGORIA_TODOS_OS_ITENS,
      description: initialData.descricao || '',
      deposito_id: initialData.deposito_id || '',
      motivo: initialData.motivo || 'Rotina Mensal',
      ajuste_automatico: initialData.ajuste_automatico !== false,
      contagem_cega: !!initialData.contagem_cega,
      travar_deposito: !!initialData.travar_deposito,
    });
  }, [isOpen, initialData]);

  useEffect(() => {
    if (isOpen && !initialData && depositoInicial) {
      setFormData((prev) => ({ ...prev, deposito_id: depositoInicial }));
    }
  }, [isOpen, initialData, depositoInicial]);

  const handleSubmit = async (e: React.FormEvent) => {
    e.preventDefault();
    // O botão do painel não aplica o `required` do HTML: sem isto o inventário nascia sem
    // título, sem responsável e sem depósito.
    if (!formData.title.trim()) {
      toast.error('Informe o título do inventário.');
      return;
    }
    if (!formData.deposito_id) {
      toast.error('Selecione o depósito que será contado.');
      return;
    }
    if (!formData.date) {
      toast.error('Informe a data da contagem.');
      return;
    }
    if (formData.date > todayLocalISO()) {
      toast.error('A data da contagem não pode estar no futuro.');
      return;
    }
    if (!formData.responsible.trim()) {
      toast.error('Informe o responsável pela contagem.');
      return;
    }
    setLoading(true);
    try {
      await onSubmit({ ...formData, items });
      clearDraft();
    } finally {
      setLoading(false);
    }
  };

  return (
    <SidePanel
      size="medium"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={() => {
        clearDraft();
        onClose();
      }}
      onSubmit={handleSubmit}
      title={initialData ? 'Editar Inventário' : 'Novo Inventário / Auditoria'}
      subtitle="Inicie um processo de contagem física para ajuste de saldo de estoque."
      icon={ClipboardCheck}
      loading={loading}
      submitLabel={initialData ? 'Salvar Alterações' : 'Iniciar Contagem'}
    >
      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 01</div>
          <h4 className="tauze-section-title">Identificação da Auditoria</h4>
        </div>
        <div className="tauze-input-grid grid-col-2">
          <div className="tauze-field-group" style={{ gridColumn: 'span 2' }}>
            <label className="tauze-label">
              <ClipboardCheck size={14} /> Título do Inventário
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Ex: Inventário Geral - Almoxarifado Central..."
              value={formData.title}
              onChange={(e) => setFormData({ ...formData, title: e.target.value })}
              required
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <Building2 size={14} /> Depósito Alvo
            </label>
            <SearchableSelect
              value={formData.deposito_id}
              onChange={(val) => setFormData({ ...formData, deposito_id: val })}
              options={warehouses.map((w) => ({ value: w.id, label: w.nome }))}
              placeholder="Selecione onde será a contagem..."
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <FileText size={14} /> Motivo da Auditoria
            </label>
            <select
              className="tauze-input"
              value={formData.motivo}
              onChange={(e) => setFormData({ ...formData, motivo: e.target.value })}
            >
              <option value="Rotina Mensal">Rotina Mensal / Cíclico</option>
              <option value="Fechamento de Safra">Fechamento de Safra</option>
              <option value="Suspeita de Desvio">Suspeita de Desvio / Perda</option>
              <option value="Troca de Gestão">Troca de Gestão</option>
            </select>
          </div>
        </div>
        {abc.length > 0 && (
          <div
            style={{
              marginTop: 12,
              padding: '10px 14px',
              borderRadius: 12,
              border: '1px solid hsl(var(--border))',
              fontSize: 12,
            }}
          >
            <b>Contagem cíclica sugerida (curva ABC deste depósito)</b>
            <div style={{ margin: '6px 0' }}>
              {(['A', 'B', 'C'] as const)
                .map((c, i) => {
                  const q = abc.filter((x) => x.classification === c).length;
                  const quando = ['contar todo mês', 'a cada 3 meses', 'a cada 6 meses'][i];
                  return `Classe ${c}: ${q} ${q === 1 ? 'item' : 'itens'} (${quando})`;
                })
                .join(' · ')}
            </div>
            <button
              type="button"
              className="glass-btn secondary"
              onClick={() =>
                setFormData({
                  ...formData,
                  description: `Ciclo classe A: ${abc
                    .filter((i) => i.classification === 'A')
                    .map((i) => i.nome)
                    .join(', ')}`,
                })
              }
            >
              Listar a classe A na descrição
            </button>
          </div>
        )}
        <div className="tauze-input-grid grid-col-2" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Calendar size={14} /> Data da Contagem
            </label>
            <input
              className="tauze-input"
              type="date"
              value={formData.date}
              onChange={(e) => setFormData({ ...formData, date: e.target.value })}
              required
            />
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label">
              <User size={14} /> Responsável
            </label>
            <input
              className="tauze-input"
              type="text"
              placeholder="Nome do conferente..."
              value={formData.responsible}
              onChange={(e) => setFormData({ ...formData, responsible: e.target.value })}
              required
            />
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 02</div>
          <h4 className="tauze-section-title">Escopo e Regras</h4>
        </div>
        <div className="tauze-input-grid grid-col-1">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Layers size={14} /> Categoria de Itens
            </label>
            <SearchableSelect
              value={formData.category}
              onChange={(val: any) => setFormData({ ...formData, category: val })}
              options={[
                { value: CATEGORIA_TODOS_OS_ITENS, label: CATEGORIA_TODOS_OS_ITENS },
                ...categorias.map((nome) => ({ value: nome, label: nome })),
                // inventário antigo aberto com um rótulo que não existe mais na lista
                ...(formData.category &&
                formData.category !== CATEGORIA_TODOS_OS_ITENS &&
                !categorias.includes(formData.category)
                  ? [{ value: formData.category, label: formData.category }]
                  : []),
              ]}
            />
          </div>
        </div>
        <div className="tauze-input-grid grid-col-2" style={{ marginTop: '16px' }}>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <ArrowRight size={14} /> Tipo de Ajuste Automático
            </label>
            <div className="tauze-form-radio-group" style={{ flexDirection: 'column', gap: '8px' }}>
              <div
                className={`tauze-form-radio-item ${formData.ajuste_automatico ? 'active' : ''}`}
                onClick={() =>
                  setFormData({ ...formData, ajuste_automatico: true, travar_deposito: true })
                }
              >
                <RefreshCcw size={16} />
                <span>Ajustar Saldo</span>
              </div>
              <div
                className={`tauze-form-radio-item ${!formData.ajuste_automatico ? 'active' : ''}`}
                onClick={() => setFormData({ ...formData, ajuste_automatico: false })}
              >
                <ClipboardCheck size={16} />
                <span>Apenas Conferência</span>
              </div>
            </div>
          </div>

          <div className="tauze-field-group">
            <label className="tauze-label" style={{ color: '#0f172a' }}>
              <EyeOff size={14} /> Modalidade de Contagem
            </label>
            <div
              className="tauze-form-radio-item"
              style={{
                marginTop: '8px',
                background: formData.contagem_cega ? '#f8fafc' : 'white',
                border: formData.contagem_cega
                  ? '1px solid #475569'
                  : '1px solid hsl(var(--border))',
                cursor: 'pointer',
              }}
              onClick={() => setFormData({ ...formData, contagem_cega: !formData.contagem_cega })}
            >
              <input
                type="checkbox"
                checked={formData.contagem_cega}
                readOnly
                style={{ width: '18px', height: '18px', accentColor: '#334155' }}
              />
              <div style={{ display: 'flex', flexDirection: 'column' }}>
                <span style={{ fontWeight: 800, color: '#334155', fontSize: '13px' }}>
                  Contagem Cega
                </span>
                <span style={{ fontSize: '11px', color: '#64748b' }}>
                  Oculta o saldo esperado do aplicativo.
                </span>
              </div>
            </div>
            <div
              className="tauze-form-radio-item"
              style={{
                marginTop: '8px',
                background: formData.travar_deposito ? '#f8fafc' : 'white',
                border: formData.travar_deposito
                  ? '1px solid #475569'
                  : '1px solid hsl(var(--border))',
                cursor: 'pointer',
              }}
              onClick={() => {
                // Com ajuste automático o depósito fica travado: o saldo do sistema não pode mudar
                // entre a contagem e a aprovação (senão vira divergência falsa).
                if (formData.ajuste_automatico) {
                  return;
                }
                setFormData({ ...formData, travar_deposito: !formData.travar_deposito });
              }}
            >
              <input
                type="checkbox"
                checked={!!formData.travar_deposito || !!formData.ajuste_automatico}
                readOnly
                style={{ width: '18px', height: '18px', accentColor: '#334155' }}
              />
              <div style={{ display: 'flex', flexDirection: 'column' }}>
                <span style={{ fontWeight: 800, color: '#334155', fontSize: '13px' }}>
                  Travar o depósito durante a contagem
                </span>
                <span style={{ fontSize: '11px', color: '#64748b' }}>
                  Entradas, saídas e transferências ficam bloqueadas até concluir ou excluir o
                  inventário.
                </span>
              </div>
            </div>
          </div>
        </div>
      </section>

      <section className="tauze-form-section">
        <div className="tauze-section-header">
          <div className="tauze-section-badge">PASSO 03</div>
          <h4 className="tauze-section-title">Detalhes e Instruções</h4>
        </div>
        <div className="tauze-input-grid grid-col-1">
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Search size={14} /> Instruções para a Equipe
            </label>
            <textarea
              className="tauze-input tauze-textarea"
              placeholder="Ex: Contar todas as sacarias fechadas. Verificar lotes de vacinas no refrigerador..."
              value={formData.description}
              onChange={(e) => setFormData({ ...formData, description: e.target.value })}
              style={{ minHeight: '80px' }}
            />
          </div>
        </div>

        <div className="tauze-input-grid grid-col-1" style={{ marginTop: '16px' }}>
          <div
            style={{
              display: 'flex',
              alignItems: 'flex-start',
              gap: '12px',
              padding: '16px',
              borderRadius: '12px',
              background: '#fff7ed',
              border: '1px solid #ffedd5',
            }}
          >
            <AlertTriangle size={24} style={{ color: '#ea580c', flexShrink: 0 }} />
            <p style={{ margin: 0, fontSize: '13px', lineHeight: 1.5, color: '#9a3412' }}>
              <strong>Atenção:</strong>{' '}
              {formData.travar_deposito
                ? 'com a trava ligada, o depósito não aceita movimentações até o inventário ser concluído ou excluído. Não deixe o inventário aberto por muitos dias.'
                : 'sem a trava, entradas e saídas lançadas no depósito antes de finalizar aparecem como divergência: evite movimentar o depósito até concluir.'}
            </p>
          </div>
        </div>
      </section>
    </SidePanel>
  );
};
