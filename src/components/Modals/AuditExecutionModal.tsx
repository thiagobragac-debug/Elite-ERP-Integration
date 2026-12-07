import React, { useState, useEffect, useMemo } from 'react';
import { SidePanel } from '../Layout/SidePanel';
import {
  ClipboardCheck,
  Search,
  Plus,
  AlertTriangle,
  CheckSquare,
  Square,
  Save,
} from 'lucide-react';
import { supabase } from '../../lib/supabase';
import { useTenant } from '../../contexts/TenantContext';
import { useQueryClient, useMutation, useQuery } from '@tanstack/react-query';
import toast from 'react-hot-toast';
import { formatDateBR } from '../../utils/date';
import { SearchableSelect } from '../Forms/SearchableSelect';
import { categoriaEntraNoInventario, validarContagem } from '../../utils/inventarioCategorias';

interface AuditExecutionModalProps {
  isOpen: boolean;
  onClose: () => void;
  audit: any | null;
}

export const AuditExecutionModal: React.FC<AuditExecutionModalProps> = ({
  isOpen,
  onClose,
  audit,
}) => {
  const { activeTenantId } = useTenant();
  const queryClient = useQueryClient();
  const [searchTerm, setSearchTerm] = useState('');
  const [loading, setLoading] = useState(false);

  // State to hold user input
  // key: "produto_id|lote"
  const [counts, setCounts] = useState<
    Record<string, { quantidade: string; confirmado_zero: boolean; is_extra: boolean }>
  >({});

  // State for extra items added by the user
  const [extraItems, setExtraItems] = useState<any[]>([]);
  const [buscandoExtra, setBuscandoExtra] = useState(false);

  // Nome do depósito para o cabeçalho (antes aparecia o identificador interno).
  const { data: depositoNome } = useQuery({
    queryKey: ['audit_deposito_nome', audit?.deposito_id, activeTenantId],
    queryFn: async () => {
      const { data } = await supabase
        .from('depositos')
        .select('nome')
        .eq('id', audit.deposito_id)
        .eq('tenant_id', activeTenantId)
        .maybeSingle();
      return data?.nome || null;
    },
    enabled: isOpen && !!audit?.deposito_id && !!activeTenantId,
  });

  // Produtos que podem entrar como "item extra": achados na prateleira sem saldo no sistema.
  // Sem isto, um depósito com saldo zero (ou um produto zerado) não tinha como ser contado.
  const { data: produtosDoEscopo = [] } = useQuery({
    queryKey: ['audit_produtos_extra', audit?.id, activeTenantId],
    queryFn: async () => {
      const { data, error } = await supabase
        .from('produtos')
        .select('id, nome, unidade, categorias_sistema!produtos_categoria_id_fkey (nome)')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .eq('is_storable', true)
        .neq('tipo', 'servico')
        .order('nome')
        .limit(1000);
      if (error) {
        throw error;
      }
      return (data || []).filter((p: any) =>
        categoriaEntraNoInventario(audit?.categoria, p.categorias_sistema?.nome)
      );
    },
    enabled: isOpen && !!audit && !!activeTenantId && buscandoExtra,
  });

  // Fetch Expected Items
  const { data: expectedItems = [], isLoading: isLoadingExpected } = useQuery({
    queryKey: ['audit_expected_items', audit?.id, activeTenantId],
    queryFn: async () => {
      if (!audit || !audit.deposito_id) {
        return [];
      }

      const query = supabase
        .from('saldos_estoque')
        .select(
          `
          produto_id,
          lote,
          data_validade,
          quantidade,
          produtos (
            id,
            nome,
            unidade,
            categorias_sistema!produtos_categoria_id_fkey (nome)
          )
        `
        )
        .eq('tenant_id', activeTenantId)
        .eq('deposito_id', audit.deposito_id)
        .gt('quantidade', 0);

      const { data, error } = await query;
      if (error) {
        throw error;
      }

      // Escopo por categoria do cadastro (aceita também os rótulos fixos de inventários antigos).
      return (data || []).filter((row: any) =>
        categoriaEntraNoInventario(audit.categoria, row.produtos?.categorias_sistema?.nome)
      );
    },
    enabled: isOpen && !!audit && !!activeTenantId,
  });

  // Reseta o estado local ao abrir/trocar a auditoria (ajuste durante o render)
  const [prevOpenAudit, setPrevOpenAudit] = useState<{ isOpen: boolean; audit: any }>({
    isOpen,
    audit,
  });
  if (prevOpenAudit.isOpen !== isOpen || prevOpenAudit.audit !== audit) {
    setPrevOpenAudit({ isOpen, audit });
    if (isOpen) {
      setCounts({});
      setExtraItems([]);
      setSearchTerm('');
      setBuscandoExtra(false);
    }
  }

  const allItems = useMemo(() => {
    const list = expectedItems.map((e: any) => ({
      key: `${e.produto_id}|${e.lote || 'GERAL'}`,
      produto_id: e.produto_id,
      nome: e.produtos?.nome || 'Desconhecido',
      unidade: e.produtos?.unidade || 'UN',
      lote: e.lote || 'GERAL',
      data_validade: e.data_validade,
      is_extra: false,
    }));

    extraItems.forEach((e) => {
      list.push({
        key: `${e.produto_id}|${e.lote || 'GERAL'}`,
        produto_id: e.produto_id,
        nome: e.nome,
        unidade: e.unidade,
        lote: e.lote || 'GERAL',
        data_validade: e.data_validade,
        is_extra: true,
      });
    });

    return list.sort((a, b) => a.nome.localeCompare(b.nome));
  }, [expectedItems, extraItems]);

  const filteredItems = useMemo(() => {
    if (!searchTerm) {
      return allItems;
    }
    return allItems.filter(
      (item) =>
        item.nome.toLowerCase().includes(searchTerm.toLowerCase()) ||
        item.lote.toLowerCase().includes(searchTerm.toLowerCase())
    );
  }, [allItems, searchTerm]);

  const updateCount = (key: string, field: 'quantidade' | 'confirmado_zero', value: any) => {
    setCounts((prev) => {
      const curr = prev[key] || { quantidade: '', confirmado_zero: false, is_extra: false };
      return {
        ...prev,
        [key]: { ...curr, [field]: value },
      };
    });
  };

  const opcoesExtra = useMemo(() => {
    const jaNaLista = new Set(allItems.map((i) => i.produto_id));
    return produtosDoEscopo
      .filter((p: any) => !jaNaLista.has(p.id))
      .map((p: any) => ({ value: p.id, label: `${p.nome} (${p.unidade || 'un'})` }));
  }, [produtosDoEscopo, allItems]);

  const handleAddExtra = (produtoId: string) => {
    const produto = produtosDoEscopo.find((p: any) => p.id === produtoId);
    if (!produto) {
      return;
    }
    setExtraItems((prev) =>
      prev.some((e) => e.produto_id === produto.id)
        ? prev
        : [
            ...prev,
            {
              produto_id: produto.id,
              nome: produto.nome,
              unidade: produto.unidade || 'UN',
              lote: 'GERAL',
              data_validade: null,
            },
          ]
    );
    setBuscandoExtra(false);
  };

  const handleRemoveExtra = (key: string, produtoId: string) => {
    setExtraItems((prev) => prev.filter((e) => e.produto_id !== produtoId));
    setCounts((prev) => {
      const { [key]: _removido, ...resto } = prev;
      return resto;
    });
  };

  const executeAuditMutation = useMutation({
    mutationFn: async (payload: any[]) => {
      const { data, error } = await supabase.rpc('execute_audit_count', {
        p_auditoria_id: audit.id,
        p_tenant_id: activeTenantId,
        p_itens: payload,
      });
      if (error) {
        throw error;
      }
      return data;
    },
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['audits'] });
      toast.success('Auditoria concluída com sucesso!');
      onClose();
    },
    onError: (err: any) => {
      const msg = String(err?.message || '');
      toast.error(
        msg.includes('INVENTARIO_VAZIO')
          ? 'Nenhum item foi contado: o inventário não pode ser concluído vazio.'
          : `Erro ao finalizar: ${msg.replace(/^[A-Z_]+:\s*/, '')}`
      );
    },
  });

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();

    if (isLoadingExpected) {
      toast.error('Aguarde a lista de itens terminar de carregar.');
      return;
    }
    // Todos os itens (os esperados e os extras) precisam de contagem. Lista vazia não conclui:
    // antes o inventário fechava com 100% de acuracidade sem nada contado.
    const problema = validarContagem(allItems, counts);
    if (problema) {
      toast.error(problema);
      return;
    }

    const payload = allItems.map((item) => {
      const state = counts[item.key] || { quantidade: '0', confirmado_zero: true };
      const qty =
        state.confirmado_zero || state.quantidade === '' ? 0 : parseFloat(state.quantidade);
      return {
        produto_id: item.produto_id,
        lote: item.lote === 'GERAL' ? null : item.lote,
        data_validade: item.data_validade,
        quantidade_encontrada: qty,
      };
    });

    setLoading(true);
    executeAuditMutation.mutate(payload, {
      onSettled: () => setLoading(false),
    });
  };

  return (
    <SidePanel
      size="large"
      isOpen={isOpen}
      onClose={onClose}
      onCancel={onClose}
      onSubmit={handleSubmit}
      title={`Executar: ${audit?.titulo}`}
      subtitle={`Depósito: ${depositoNome || '—'} | ${audit?.categoria || 'Todos os Itens'}`}
      icon={ClipboardCheck}
      loading={loading}
      submitLabel={
        audit?.ajuste_automatico === false ? 'Finalizar Conferência' : 'Finalizar e Aplicar Ajustes'
      }
    >
      <div
        className="tauze-controls-row"
        style={{ padding: 0, border: 'none', marginBottom: '16px' }}
      >
        <div className="tauze-search-wrapper" style={{ flex: 1 }}>
          <Search size={18} className="s-icon" />
          <input
            type="text"
            className="tauze-search-input"
            placeholder="Buscar por produto ou lote..."
            value={searchTerm}
            onChange={(e) => setSearchTerm(e.target.value)}
          />
        </div>
        <button
          type="button"
          className="icon-btn-secondary"
          onClick={() => setBuscandoExtra((v) => !v)}
          title="Adicionar Item Extra"
        >
          <Plus size={20} />
        </button>
      </div>

      {buscandoExtra && (
        <div style={{ marginBottom: '16px' }}>
          <label className="tauze-label">Item encontrado no depósito sem saldo no sistema</label>
          <SearchableSelect
            value=""
            onChange={(val: any) => handleAddExtra(val)}
            options={opcoesExtra}
            placeholder="Busque o produto pelo nome..."
          />
        </div>
      )}

      <div
        style={{
          display: 'flex',
          alignItems: 'flex-start',
          gap: '12px',
          padding: '12px',
          borderRadius: '8px',
          background: '#fff7ed',
          border: '1px solid #ffedd5',
          marginBottom: '16px',
        }}
      >
        <AlertTriangle size={20} style={{ color: '#ea580c', flexShrink: 0 }} />
        <p style={{ margin: 0, fontSize: '12px', lineHeight: 1.5, color: '#9a3412' }}>
          <strong>Atenção:</strong> Você deve preencher a quantidade física real encontrada para
          todos os itens. Se um item não for encontrado, marque a caixa "Estoque zero". Não deixe
          itens em branco. Achou um produto que não está na lista? Inclua pelo botão "+".
        </p>
      </div>

      <div style={{ overflowX: 'auto' }}>
        <table style={{ width: '100%', borderCollapse: 'collapse', textAlign: 'left' }}>
          <thead>
            <tr>
              <th
                style={{
                  padding: '12px 8px',
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  borderBottom: '1px solid hsl(var(--border))',
                }}
              >
                PRODUTO
              </th>
              <th
                style={{
                  padding: '12px 8px',
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  borderBottom: '1px solid hsl(var(--border))',
                }}
              >
                LOTE / VAL.
              </th>
              <th
                style={{
                  padding: '12px 8px',
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  borderBottom: '1px solid hsl(var(--border))',
                }}
              >
                QTD FÍSICA
              </th>
              <th
                style={{
                  padding: '12px 8px',
                  fontSize: '10px',
                  color: 'hsl(var(--text-muted))',
                  borderBottom: '1px solid hsl(var(--border))',
                  width: '110px',
                }}
              >
                ESTOQUE ZERO?
              </th>
            </tr>
          </thead>
          <tbody>
            {isLoadingExpected ? (
              <tr>
                <td colSpan={4} style={{ padding: '24px', textAlign: 'center', color: '#64748b' }}>
                  Carregando itens esperados...
                </td>
              </tr>
            ) : filteredItems.length === 0 ? (
              <tr>
                <td colSpan={4} style={{ padding: '24px', textAlign: 'center', color: '#64748b' }}>
                  {searchTerm
                    ? 'Nenhum item encontrado para a busca.'
                    : 'Nenhum item com saldo neste depósito para a categoria escolhida. Inclua pelo botão "+" o que for encontrado na contagem.'}
                </td>
              </tr>
            ) : (
              filteredItems.map((item) => {
                const state = counts[item.key] || { quantidade: '', confirmado_zero: false };
                const isZeroed = state.confirmado_zero;
                return (
                  <tr
                    key={item.key}
                    style={{
                      background: isZeroed ? '#f8fafc' : 'transparent',
                      opacity: isZeroed ? 0.7 : 1,
                    }}
                  >
                    <td
                      style={{
                        padding: '12px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      }}
                    >
                      <div
                        style={{
                          fontWeight: 600,
                          fontSize: '13px',
                          color: 'hsl(var(--text-main))',
                        }}
                      >
                        {item.nome}
                      </div>
                      {item.is_extra && (
                        <span
                          style={{
                            fontSize: '10px',
                            color: '#3b82f6',
                            background: '#eff6ff',
                            padding: '2px 6px',
                            borderRadius: '4px',
                          }}
                        >
                          Extra
                        </span>
                      )}
                      {item.is_extra && (
                        <button
                          type="button"
                          onClick={() => handleRemoveExtra(item.key, item.produto_id)}
                          style={{
                            marginLeft: '8px',
                            fontSize: '10px',
                            color: '#dc2626',
                            background: 'transparent',
                            border: 'none',
                            cursor: 'pointer',
                            textDecoration: 'underline',
                          }}
                        >
                          remover
                        </button>
                      )}
                    </td>
                    <td
                      style={{
                        padding: '12px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      }}
                    >
                      <div style={{ fontSize: '12px', color: 'hsl(var(--text-main))' }}>
                        {item.lote}
                      </div>
                      <div style={{ fontSize: '10px', color: 'hsl(var(--text-muted))' }}>
                        {formatDateBR(item.data_validade, 'Sem Validade')}
                      </div>
                    </td>
                    <td
                      style={{
                        padding: '12px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                      }}
                    >
                      <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                        <input
                          type="number"
                          step="0.01"
                          min="0"
                          disabled={isZeroed}
                          value={state.quantidade}
                          onChange={(e) => updateCount(item.key, 'quantidade', e.target.value)}
                          className="tauze-input"
                          style={{
                            width: '100px',
                            margin: 0,
                            padding: '4px 8px',
                            background: isZeroed ? '#f1f5f9' : 'white',
                          }}
                          placeholder="Qtd..."
                        />
                        <span
                          style={{
                            fontSize: '11px',
                            color: 'hsl(var(--text-muted))',
                            fontWeight: 800,
                          }}
                        >
                          {item.unidade}
                        </span>
                      </div>
                    </td>
                    <td
                      style={{
                        padding: '12px 8px',
                        borderBottom: '1px solid hsl(var(--border) / 0.5)',
                        textAlign: 'center',
                      }}
                    >
                      <div
                        style={{
                          cursor: 'pointer',
                          display: 'flex',
                          justifyContent: 'center',
                          alignItems: 'center',
                        }}
                        onClick={() => {
                          updateCount(item.key, 'confirmado_zero', !isZeroed);
                          if (!isZeroed) {
                            updateCount(item.key, 'quantidade', ''); // clear input when marked as zero
                          }
                        }}
                      >
                        {isZeroed ? (
                          <CheckSquare size={20} color="#10b981" />
                        ) : (
                          <Square size={20} color="#cbd5e1" />
                        )}
                      </div>
                    </td>
                  </tr>
                );
              })
            )}
          </tbody>
        </table>
      </div>
    </SidePanel>
  );
};
