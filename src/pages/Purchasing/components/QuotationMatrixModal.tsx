import React, { useState, useEffect } from 'react';
import {
  BarChart2,
  X,
  TrendingDown,
  Clock,
  CheckCircle2,
  Building2,
  ShieldAlert,
  Check,
  ArrowRight,
  Sparkles,
} from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { supabase } from '../../../lib/supabase';
import { LoadingSkeleton } from '../../../components/Feedback/LoadingSkeleton';
import { SidePanel } from '../../../components/Layout/SidePanel';
import { normalizarPropostas, motivoNaoAprovar, brl } from '../utils/cotacao';

interface SupplierBid {
  supplier_id?: string;
  price?: number | string;
  delivery_days?: number | string;
  // Fallbacks support
  name?: string;
  parceiro_nome?: string;
  preco?: number | string;
  deliveryDays?: number | string;
  prazo_entrega?: number | string;
  isWinner?: boolean;
  vencedor?: boolean;
}

interface QuotationMatrixModalProps {
  isOpen: boolean;
  onClose: () => void;
  quotation: any;
  onApprove: (quotationId: string, supplier: any) => Promise<void>;
  /** Sem permissão de aprovar, o botão de contratar fica desabilitado. */
  podeAprovar?: boolean;
}

export const QuotationMatrixModal: React.FC<QuotationMatrixModalProps> = ({
  isOpen,
  onClose,
  quotation,
  onApprove,
  podeAprovar = true,
}) => {
  const [suppliers, setSuppliers] = useState<Record<string, string>>({});
  const [statusFornecedor, setStatusFornecedor] = useState<Record<string, string>>({});
  const [approvingId, setApprovingId] = useState<string | null>(null);
  const [loading, setLoading] = useState(false);

  const fetchSuppliersList = async () => {
    setLoading(true);
    try {
      const tenantId = quotation.tenant_id;
      if (tenantId) {
        const { data } = await supabase
          .from('parceiros')
          .select('id, nome, status')
          .eq('tenant_id', tenantId);

        if (data) {
          const map: Record<string, string> = {};
          const st: Record<string, string> = {};
          data.forEach((s) => {
            map[s.id] = s.nome;
            st[s.id] = s.status;
          });
          setSuppliers(map);
          setStatusFornecedor(st);
        }
      }
    } catch (err) {
      console.error('[QuotationMatrixModal] Error fetching suppliers:', err);
    } finally {
      setLoading(false);
    }
  };

  useEffect(() => {
    if (isOpen && quotation) {
      queueMicrotask(() => fetchSuppliersList());
    }
  }, [isOpen, quotation]);

  if (!quotation) {
    return null;
  }

  // Propostas normalizadas (mesma regra da lista): o comparativo é pelo CUSTO TOTAL
  // (preço × quantidade + frete), não pelo preço unitário.
  const bids = normalizarPropostas(quotation, suppliers, statusFornecedor).map((p) => ({
    ...p,
    resolvedName: p.nome,
    parsedPrice: p.preco,
    parsedDeliveryDays: p.prazo,
    isWinner: p.vencedor,
  }));

  const custosValidos = bids.filter((b) => b.valida).map((b) => b.custoTotal);
  const minCost = custosValidos.length > 0 ? Math.min(...custosValidos) : 0;

  const validDays = bids.map((b) => b.parsedDeliveryDays).filter((d) => d > 0);
  const minDays = validDays.length > 0 ? Math.min(...validDays) : 0;

  const handleSelectWinner = async (bid: any, index: number) => {
    setApprovingId(index.toString());
    try {
      await onApprove(quotation.id, bid);
    } catch (err) {
      console.error(err);
    } finally {
      setApprovingId(null);
    }
  };

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      onSubmit={(e) => {
        e.preventDefault();
        onClose();
      }}
      title="Matriz Comparativa de Fornecedores"
      subtitle={`Análise das propostas comerciais para o item: ${quotation.titulo || 'N/A'}`}
      icon={BarChart2}
      hideSubmit={true}
      size="large"
    >
      <div
        style={{
          gridColumn: 'span 2',
          display: 'flex',
          flexDirection: 'column',
          gap: '16px',
          width: '100%',
        }}
      >
        {loading ? (
          <LoadingSkeleton variant="table" rows={3} columns={4} fullScreen={false} />
        ) : bids.length === 0 ? (
          <div
            style={{
              padding: '48px',
              textAlign: 'center',
              background: 'hsl(var(--bg-main)/0.2)',
              borderRadius: '20px',
              border: '1px dashed hsl(var(--border))',
            }}
          >
            <ShieldAlert size={36} color="hsl(var(--warning))" style={{ margin: '0 auto 12px' }} />
            <h3
              style={{
                fontSize: '15px',
                fontWeight: 800,
                color: 'hsl(var(--text-main))',
                marginBottom: '4px',
              }}
            >
              Nenhuma Proposta Recebida
            </h3>
            <p style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
              Este mapa de cotação ainda não possui propostas de fornecedores cadastradas.
            </p>
          </div>
        ) : (
          <>
            {/* Header com os Destaques Inteligentes */}
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '16px' }}>
              <div
                style={{
                  padding: '16px',
                  background: 'rgba(16, 185, 129, 0.04)',
                  border: '1.5px solid rgba(16, 185, 129, 0.25)',
                  borderRadius: '16px',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                }}
              >
                <div
                  style={{
                    background: '#10b981',
                    color: 'white',
                    padding: '10px',
                    borderRadius: '12px',
                  }}
                >
                  <TrendingDown size={20} />
                </div>
                <div>
                  <span
                    style={{
                      fontSize: '10px',
                      fontWeight: 800,
                      color: '#10b981',
                      textTransform: 'uppercase',
                      letterSpacing: '0.05em',
                    }}
                  >
                    Foco em Economia
                  </span>
                  <h4
                    style={{
                      fontSize: '13px',
                      fontWeight: 800,
                      margin: '2px 0 0',
                      color: 'hsl(var(--text-main))',
                    }}
                  >
                    Menor Custo Total
                  </h4>
                  <span style={{ fontSize: '14px', fontWeight: 900, color: '#10b981' }}>
                    {minCost > 0 ? brl(minCost) : '---'}
                  </span>
                </div>
              </div>

              <div
                style={{
                  padding: '16px',
                  background: 'rgba(59, 130, 246, 0.04)',
                  border: '1.5px solid rgba(59, 130, 246, 0.25)',
                  borderRadius: '16px',
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                }}
              >
                <div
                  style={{
                    background: '#3b82f6',
                    color: 'white',
                    padding: '10px',
                    borderRadius: '12px',
                  }}
                >
                  <Clock size={20} />
                </div>
                <div>
                  <span
                    style={{
                      fontSize: '10px',
                      fontWeight: 800,
                      color: '#3b82f6',
                      textTransform: 'uppercase',
                      letterSpacing: '0.05em',
                    }}
                  >
                    Foco em Agilidade
                  </span>
                  <h4
                    style={{
                      fontSize: '13px',
                      fontWeight: 800,
                      margin: '2px 0 0',
                      color: 'hsl(var(--text-main))',
                    }}
                  >
                    Melhor Prazo de Entrega
                  </h4>
                  <span style={{ fontSize: '14px', fontWeight: 900, color: '#3b82f6' }}>
                    {minDays > 0 ? `${minDays} ${minDays === 1 ? 'dia' : 'dias'}` : '---'}
                  </span>
                </div>
              </div>
            </div>

            {/* Tabela de Grid Translúcida Premium */}
            <div
              style={{
                background: 'hsl(var(--bg-main)/0.2)',
                borderRadius: '20px',
                border: '1px solid hsl(var(--border))',
                overflow: 'hidden',
              }}
            >
              <div
                style={{
                  display: 'grid',
                  gridTemplateColumns: '2fr 1fr 1fr 1.5fr',
                  padding: '16px 24px',
                  background: 'hsl(var(--bg-main)/0.4)',
                  borderBottom: '1px solid hsl(var(--border))',
                  fontSize: '11px',
                  fontWeight: 800,
                  color: 'hsl(var(--text-muted))',
                  textTransform: 'uppercase',
                  letterSpacing: '0.05em',
                }}
              >
                <div>Fornecedor</div>
                <div style={{ textAlign: 'center' }}>Preço · Custo total</div>
                <div style={{ textAlign: 'center' }}>Prazo de Entrega</div>
                <div style={{ textAlign: 'right' }}>Ação</div>
              </div>

              <div style={{ display: 'flex', flexDirection: 'column' }}>
                <AnimatePresence>
                  {bids.map((bid, index) => {
                    const isLowest = bid.valida && bid.custoTotal === minCost && minCost > 0;
                    const motivoBloqueio = motivoNaoAprovar(bid);
                    const isFastest = bid.parsedDeliveryDays === minDays && minDays > 0;
                    const isRowWinner = bid.isWinner;
                    const isAnyWinner = bids.some((b) => b.isWinner);

                    return (
                      <motion.div
                        key={index}
                        initial={{ opacity: 0, y: 8 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0 }}
                        transition={{ delay: index * 0.05 }}
                        style={{
                          display: 'grid',
                          gridTemplateColumns: '2fr 1fr 1fr 1.5fr',
                          padding: '18px 24px',
                          alignItems: 'center',
                          borderBottom:
                            index === bids.length - 1 ? 'none' : '1px solid hsl(var(--border))',
                          background: isRowWinner
                            ? 'rgba(16, 185, 129, 0.05)'
                            : isLowest
                              ? 'rgba(16, 185, 129, 0.015)'
                              : 'transparent',
                          borderLeft: isRowWinner
                            ? '4px solid #10b981'
                            : isLowest
                              ? '4px solid rgba(16, 185, 129, 0.5)'
                              : isFastest
                                ? '4px solid rgba(59, 130, 246, 0.5)'
                                : '4px solid transparent',
                          transition: 'all 0.25s ease',
                        }}
                      >
                        {/* Parceiro */}
                        <div style={{ display: 'flex', flexDirection: 'column', gap: '4px' }}>
                          <span
                            style={{
                              fontSize: '13px',
                              fontWeight: 800,
                              color: 'hsl(var(--text-main))',
                            }}
                          >
                            {bid.resolvedName}
                          </span>
                          <div style={{ display: 'flex', gap: '6px', flexWrap: 'wrap' }}>
                            {isRowWinner && (
                              <span
                                className="status-pill active"
                                style={{
                                  fontSize: '8px',
                                  padding: '1px 6px',
                                  fontWeight: 950,
                                  background: '#ecfdf5',
                                  color: '#10b981',
                                  border: '1px solid #a7f3d0',
                                }}
                              >
                                CONTRATADO
                              </span>
                            )}
                            {isLowest && (
                              <span
                                className="status-pill active"
                                style={{
                                  fontSize: '8px',
                                  padding: '1px 6px',
                                  fontWeight: 950,
                                  background: 'rgba(16, 185, 129, 0.1)',
                                  color: '#10b981',
                                  border: '1px solid rgba(16, 185, 129, 0.2)',
                                }}
                              >
                                MENOR CUSTO TOTAL
                              </span>
                            )}
                            {motivoBloqueio && (
                              <span
                                className="status-pill"
                                title={motivoBloqueio}
                                style={{
                                  fontSize: '8px',
                                  padding: '1px 6px',
                                  fontWeight: 950,
                                  background: 'rgba(239, 68, 68, 0.1)',
                                  color: '#ef4444',
                                  border: '1px solid rgba(239, 68, 68, 0.25)',
                                }}
                              >
                                {bid.statusFornecedor === 'BLOQUEADO'
                                  ? 'FORNECEDOR BLOQUEADO'
                                  : bid.statusFornecedor === 'INATIVO'
                                    ? 'FORNECEDOR INATIVO'
                                    : 'PROPOSTA INVÁLIDA'}
                              </span>
                            )}
                            {isFastest && (
                              <span
                                className="status-pill info"
                                style={{
                                  fontSize: '8px',
                                  padding: '1px 6px',
                                  fontWeight: 950,
                                  background: 'rgba(59, 130, 246, 0.1)',
                                  color: '#3b82f6',
                                  border: '1px solid rgba(59, 130, 246, 0.2)',
                                }}
                              >
                                MAIS RÁPIDO
                              </span>
                            )}
                          </div>
                        </div>

                        {/* Preço */}
                        <div style={{ textAlign: 'center' }}>
                          <span
                            style={{
                              fontSize: '13px',
                              fontWeight: isLowest ? 900 : 700,
                              color: isLowest ? '#10b981' : 'hsl(var(--text-main))',
                            }}
                          >
                            {brl(bid.parsedPrice)}
                          </span>
                          <div
                            style={{
                              fontSize: '11px',
                              fontWeight: 800,
                              color: 'hsl(var(--text-muted))',
                              marginTop: '2px',
                            }}
                            title={`${quotation.quantidade} ${quotation.unidade} × ${brl(bid.preco)}${bid.frete > 0 ? ` + frete ${brl(bid.frete)}` : ''}`}
                          >
                            Total {brl(bid.custoTotal)}
                            {bid.frete > 0 ? ` (frete ${brl(bid.frete)})` : ''}
                          </div>
                        </div>

                        {/* Prazo */}
                        <div style={{ textAlign: 'center' }}>
                          <span
                            style={{
                              fontSize: '13px',
                              fontWeight: isFastest ? 900 : 700,
                              color: isFastest ? '#3b82f6' : 'hsl(var(--text-main))',
                              display: 'inline-flex',
                              alignItems: 'center',
                              gap: '4px',
                            }}
                          >
                            <Clock size={12} />
                            {bid.parsedDeliveryDays} {bid.parsedDeliveryDays === 1 ? 'dia' : 'dias'}
                          </span>
                          {(bid.condicao || bid.validade) && (
                            <small style={{ display: 'block', color: 'hsl(var(--text-muted))' }}>
                              {bid.condicao}
                              {bid.condicao && bid.validade ? ' · ' : ''}
                              {bid.validade
                                ? `válida até ${bid.validade.slice(0, 10).split('-').reverse().join('/')}`
                                : ''}
                            </small>
                          )}
                        </div>

                        {/* Botão de Decisão */}
                        <div style={{ display: 'flex', justifyContent: 'flex-end' }}>
                          {isRowWinner ? (
                            <div
                              style={{
                                display: 'flex',
                                alignItems: 'center',
                                gap: '6px',
                                color: '#10b981',
                                fontSize: '11px',
                                fontWeight: 900,
                              }}
                            >
                              <CheckCircle2 size={16} />
                              VENCEDOR APROVADO
                            </div>
                          ) : quotation.status === 'closed' ? (
                            <span
                              style={{
                                fontSize: '11px',
                                color: 'hsl(var(--text-muted))',
                                fontWeight: 600,
                              }}
                            >
                              Cotação Encerrada
                            </span>
                          ) : (
                            <button
                              type="button"
                              className="primary-btn"
                              disabled={approvingId !== null || !!motivoBloqueio || !podeAprovar}
                              title={
                                !podeAprovar
                                  ? 'Seu perfil não pode aprovar cotações'
                                  : motivoBloqueio || 'Contratar este fornecedor'
                              }
                              onClick={() => handleSelectWinner(bid, index)}
                              style={{
                                padding: '6px 12px',
                                fontSize: '11px',
                                borderRadius: '10px',
                                background: isLowest ? '#10b981' : 'hsl(var(--brand))',
                                border: 'none',
                                opacity: approvingId !== null ? 0.6 : 1,
                                height: 'auto',
                              }}
                            >
                              {approvingId === index.toString() ? (
                                <div
                                  style={{
                                    width: '12px',
                                    height: '12px',
                                    border: '2px solid rgba(255,255,255,0.2)',
                                    borderTopColor: 'white',
                                    borderRadius: '50%',
                                    animation: 'spin 0.6s linear infinite',
                                  }}
                                />
                              ) : (
                                <>
                                  Aprovar
                                  <ArrowRight size={12} style={{ marginLeft: '4px' }} />
                                </>
                              )}
                            </button>
                          )}
                        </div>
                      </motion.div>
                    );
                  })}
                </AnimatePresence>
              </div>
            </div>
          </>
        )}
      </div>
      <style>{`
        @keyframes spin { to { transform: rotate(360deg); } }
      `}</style>
    </SidePanel>
  );
};
