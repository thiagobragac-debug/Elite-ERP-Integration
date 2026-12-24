import { concordar } from '../../../lib/concordar';
import React, { useState, useEffect } from 'react';
import { supabase } from '../../../lib/supabase';
import toast from 'react-hot-toast';
import { useTenant } from '../../../contexts/TenantContext';
import { carregarPosicaoDoDeposito, ehEntrada } from '../../../lib/estoqueDeposito';
import { X, Search, Package, DollarSign, ArrowDownRight, ArrowUpRight } from 'lucide-react';
import { motion } from 'framer-motion';
import { createPortal } from 'react-dom';
import { ModernTable } from '../../../components/DataTable/ModernTable';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { situacaoLote } from '../../../lib/estoqueConsultas';

interface WarehouseStockModalProps {
  isOpen: boolean;
  onClose: () => void;
  warehouseId: string | null;
  warehouseName: string | null;
}

export const WarehouseStockModal: React.FC<WarehouseStockModalProps> = ({
  isOpen,
  onClose,
  warehouseId,
  warehouseName,
}) => {
  const [stockItems, setStockItems] = useState<any[]>([]);
  const [history, setHistory] = useState<any[]>([]);
  const [loading, setLoading] = useState(false);
  const { activeTenantId } = useTenant();
  const [activeTab, setActiveTab] = useState<'stock' | 'history' | 'lotes'>('stock');
  const [searchTerm, setSearchTerm] = useState('');
  const [lotes, setLotes] = useState<any[]>([]);

  const fetchData = async () => {
    setLoading(true);
    try {
      if (!activeTenantId || !warehouseId) {
        return;
      }
      const posicao = await carregarPosicaoDoDeposito(activeTenantId, warehouseId);
      setHistory(posicao.history);
      setStockItems(posicao.stockItems);
      // EST-20/21: lotes e validades do depósito (a aba só mostra o que tem saldo).
      const { data: l, error: errLotes } = await supabase.rpc('get_lotes_deposito', {
        p_tenant_id: activeTenantId,
        p_deposito_id: warehouseId,
        p_produto_id: null,
      });
      if (errLotes) {
        throw errLotes;
      }
      setLotes(((l || []) as any[]).filter((x) => Number(x.quantidade) > 0));
    } catch (error) {
      console.error('Erro ao carregar a posição do depósito:', error);
      toast.error('Não foi possível carregar o estoque deste depósito. Tente novamente.');
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    if (isOpen && warehouseId) {
      queueMicrotask(() => fetchData());
    }
  }, [isOpen, warehouseId]);

  if (!isOpen) {
    return null;
  }

  const filteredStock = stockItems.filter(
    (item) =>
      item.nome?.toLowerCase().includes(searchTerm.toLowerCase()) ||
      item.categoria?.toLowerCase().includes(searchTerm.toLowerCase())
  );

  const filteredHistory = history.filter((item) =>
    item.produtos?.nome?.toLowerCase().includes(searchTerm.toLowerCase())
  );

  const filteredLotes = lotes
    .filter((l) => `${l.produto_nome} ${l.lote}`.toLowerCase().includes(searchTerm.toLowerCase()))
    .map((l, i) => ({ ...l, id: `${l.produto_id}|${l.lote}|${i}` }));

  const lotesColumns = [
    {
      header: 'Insumo',
      accessor: (l: any) => <b>{l.produto_nome}</b>,
      align: 'left' as const,
    },
    { header: 'Lote', accessor: (l: any) => l.lote },
    {
      header: 'Validade',
      accessor: (l: any) =>
        l.validade
          ? new Date(`${l.validade}T12:00:00`).toLocaleDateString('pt-BR')
          : 'Sem validade',
    },
    {
      header: 'Situação',
      accessor: (l: any) => {
        const sit = situacaoLote(l.dias_para_vencer);
        return sit === 'vencido'
          ? 'Vencido'
          : sit === 'vence_logo'
            ? concordar(`Vence em ${l.dias_para_vencer} dia(s)`)
            : sit === 'ok'
              ? 'Dentro da validade'
              : '—';
      },
    },
    {
      header: 'Qtd.',
      accessor: (l: any) =>
        Number(l.quantidade).toLocaleString('pt-BR', { maximumFractionDigits: 3 }),
      align: 'right' as const,
    },
  ];

  const stockColumns = [
    {
      header: 'Insumo',
      accessor: (item: any) => (
        <div style={{ display: 'flex', flexDirection: 'column', gap: '2px', textAlign: 'left' }}>
          <span style={{ fontSize: '13px', fontWeight: 800, color: 'hsl(var(--text-main))' }}>
            {item.nome}
          </span>
          <span
            style={{
              fontSize: '10px',
              fontWeight: 700,
              color: '#94a3b8',
            }}
          >
            {item.categoria || 'Geral'}
          </span>
        </div>
      ),
    },
    {
      header: 'Saldo',
      accessor: (item: any) => (
        <div style={{ display: 'flex', alignItems: 'center', gap: '4px' }}>
          <span style={{ fontSize: '14px', fontWeight: 900, color: 'hsl(var(--text-main))' }}>
            {Number(item.saldo).toLocaleString('pt-BR')}
          </span>
          <span style={{ fontSize: '11px', fontWeight: 700, color: '#64748b' }}>
            {item.unidade}
          </span>
        </div>
      ),
    },
    {
      header: 'Custo Un.',
      accessor: (item: any) => (
        <span style={{ fontSize: '13px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}>
          {item.custo_medio.toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' })}
        </span>
      ),
    },
    {
      header: 'Total Retido',
      accessor: (item: any) => (
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            gap: '4px',
            color: '#10b981',
            fontWeight: 800,
            fontSize: '14px',
          }}
        >
          <DollarSign size={14} />
          {item.valor_total.toLocaleString('pt-BR', {
            minimumFractionDigits: 2,
            maximumFractionDigits: 2,
          })}
        </div>
      ),
    },
  ];

  const historyColumns = [
    {
      header: 'Data',
      accessor: (item: any) => {
        const d = new Date(item.created_at || new Date());
        return (
          <div style={{ display: 'flex', flexDirection: 'column' }}>
            <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))', fontSize: '12px' }}>
              {d.toLocaleDateString('pt-BR')}
            </span>
            <span style={{ fontSize: '10px', color: '#94a3b8', fontWeight: 600 }}>
              {d.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' })}
            </span>
          </div>
        );
      },
    },
    {
      header: 'Tipo',
      accessor: (item: any) => {
        const isEntry = ehEntrada(item.tipo);
        return (
          <span
            className={`status-pill ${isEntry ? 'active' : 'danger'}`}
            style={{
              display: 'inline-flex',
              gap: '4px',
              alignItems: 'center',
              padding: '4px 8px',
              fontSize: '9px',
            }}
          >
            {isEntry ? <ArrowDownRight size={12} /> : <ArrowUpRight size={12} />}
            {isEntry ? 'ENTRADA' : 'SAÍDA'}
          </span>
        );
      },
    },
    {
      header: 'Insumo',
      accessor: (item: any) => (
        <span style={{ fontWeight: 700, color: 'hsl(var(--text-main))', fontSize: '12px' }}>
          {item.produtos?.nome || 'Item Desconhecido'}
        </span>
      ),
    },
    {
      header: 'Qtd.',
      accessor: (item: any) => {
        const isEntry = ehEntrada(item.tipo);
        return (
          <span
            style={{ fontWeight: 800, color: isEntry ? '#10b981' : '#ef4444', fontSize: '13px' }}
          >
            {isEntry ? '+' : '-'}
            {Number(item.quantidade).toLocaleString('pt-BR')}
          </span>
        );
      },
    },
  ];

  return createPortal(
    <div
      className="tauze-modal-overlay"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) {
          onClose();
        }
      }}
      style={{ zIndex: 9999 }}
    >
      <motion.div
        initial={{ opacity: 0, scale: 0.95, y: 20 }}
        animate={{ opacity: 1, scale: 1, y: 0 }}
        exit={{ opacity: 0, scale: 0.95, y: 20 }}
        transition={{ type: 'spring', damping: 25, stiffness: 300 }}
        className="tauze-modal-container large"
        style={{ maxWidth: '900px', width: '95%' }}
        onClick={(e) => e.stopPropagation()}
      >
        <div className="tauze-modal-header">
          <div style={{ display: 'flex', alignItems: 'center', gap: '16px' }}>
            <div
              className="icon-wrapper"
              style={{
                background: 'rgba(255,255,255,0.1)',
                width: '44px',
                height: '44px',
                borderRadius: '12px',
                display: 'flex',
                alignItems: 'center',
                justifyContent: 'flex-end',
                color: '#38bdf8',
              }}
            >
              <Package size={22} />
            </div>
            <div>
              <h3 style={{ margin: 0, fontSize: '18px', fontWeight: 800 }}>
                {warehouseName || 'Detalhes do Depósito'}
              </h3>
              <p style={{ margin: '2px 0 0', fontSize: '12px', color: '#94a3b8', fontWeight: 500 }}>
                Posição de Estoque & Movimentações
              </p>
            </div>
          </div>
          <button className="icon-btn-secondary" onClick={onClose}>
            <X size={20} />
          </button>
        </div>

        <div
          className="tauze-modal-content"
          style={{
            display: 'flex',
            flexDirection: 'column',
            gap: '20px',
            flex: 1,
            overflow: 'hidden',
          }}
        >
          <div style={{ display: 'flex', gap: '16px', alignItems: 'center' }}>
            <div className="tauze-tab-group" style={{ margin: 0, flex: 1 }}>
              <button
                className={`tauze-tab-item ${activeTab === 'stock' ? 'active' : ''}`}
                onClick={() => setActiveTab('stock')}
                style={{ flex: 1 }}
              >
                Saldo Atual
              </button>
              <button
                className={`tauze-tab-item ${activeTab === 'history' ? 'active' : ''}`}
                onClick={() => setActiveTab('history')}
                style={{ flex: 1 }}
              >
                Extrato (Histórico)
              </button>
              <button
                className={`tauze-tab-item ${activeTab === 'lotes' ? 'active' : ''}`}
                onClick={() => setActiveTab('lotes')}
                style={{ flex: 1 }}
              >
                Lotes e validades
              </button>
            </div>

            <div
              className="tauze-search-wrapper"
              style={{ width: '280px', margin: 0, background: 'hsl(var(--bg-main))' }}
            >
              <Search size={18} className="s-icon" />
              <input
                type="text"
                className="tauze-search-input"
                placeholder="Filtrar insumo..."
                value={searchTerm}
                onChange={(e) => setSearchTerm(e.target.value)}
                style={{ background: 'transparent' }}
              />
            </div>
          </div>

          <div
            style={{
              flex: 1,
              minHeight: '400px',
              overflowY: 'auto',
              background: 'hsl(var(--bg-card))',
              border: '1px solid #f1f5f9',
              borderRadius: '16px',
            }}
          >
            {activeTab === 'lotes' ? (
              <ModernTable
                mobileCards
                emptyState={
                  <EmptyState
                    title="Nenhum lote com saldo"
                    description="Nenhum lote com saldo neste depósito."
                    icon={Search}
                  />
                }
                data={filteredLotes}
                columns={lotesColumns}
                loading={loading}
              />
            ) : activeTab === 'stock' ? (
              <ModernTable
                mobileCards
                emptyState={
                  <EmptyState
                    title="Nenhum registro encontrado"
                    description="Sua busca não retornou resultados."
                    icon={Search}
                  />
                }
                data={filteredStock}
                columns={stockColumns}
                loading={loading}
                hideHeader={true}
              />
            ) : (
              <ModernTable
                mobileCards
                emptyState={
                  <EmptyState
                    title="Nenhum registro encontrado"
                    description="Sua busca não retornou resultados."
                    icon={Search}
                  />
                }
                data={filteredHistory}
                columns={historyColumns}
                loading={loading}
                hideHeader={true}
              />
            )}

            {!loading && activeTab === 'stock' && filteredStock.length === 0 && (
              <div style={{ padding: '40px', textAlign: 'center', color: '#94a3b8' }}>
                <p style={{ fontWeight: 600, fontSize: '13px' }}>
                  Nenhum insumo encontrado neste depósito.
                </p>
              </div>
            )}

            {!loading && activeTab === 'history' && filteredHistory.length === 0 && (
              <div style={{ padding: '40px', textAlign: 'center', color: '#94a3b8' }}>
                <p style={{ fontWeight: 600, fontSize: '13px' }}>
                  Nenhuma movimentação registrada.
                </p>
              </div>
            )}
          </div>
        </div>

        <div className="tauze-modal-footer">
          <button type="button" className="glass-btn secondary" onClick={onClose}>
            Fechar
          </button>
        </div>
      </motion.div>
    </div>,
    document.body
  );
};
