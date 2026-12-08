import React, { useState } from 'react';
import { motion, AnimatePresence } from 'framer-motion';
import {
  Clock,
  Wrench,
  CheckCircle2,
  Calendar,
  Edit3,
  Trash2,
  ArrowRight,
  Package,
  XCircle,
} from 'lucide-react';
import { EmptyState } from '../../../components/Feedback/EmptyState';
import { type MaintenanceStatus } from '../hooks/useMaintenanceData';
import { formatDateBR } from '../../../utils/date';
import { rotuloTipoOS, statusOS, tipoOS, type StatusOS } from '../../../utils/manutencaoFrota';
import { ResumoTitulo } from '../../../components/Forms/ContaPagarCampos';

interface MaintenanceKanbanProps {
  orders: any[];
  searchTerm: string;
  onUpdateStatus: (data: { orderId: string; status: MaintenanceStatus }) => void;
  onOpenClosingPanel: (order: any) => void;
  onViewDetails: (order: any) => void;
  /** abre o painel para gerar a conta a pagar de uma OS que ainda não tem título */
  onGeneratePayable?: (order: any) => void;
  onEdit: (order: any) => void;
  onDelete: (id: string) => void;
  isUpdatingStatus: boolean;
  /** perfil sem escrita só consulta: sem editar, mover de coluna nem parar a OS */
  podeEscrever?: boolean;
  podeExcluir?: boolean;
}

type Coluna = {
  titulo: string;
  status: StatusOS[];
  proximo: StatusOS | null;
  textoBotao: string | null;
  cor: string;
  vazioTitulo: string;
  vazioTexto: string;
  icone: any;
};

// Uma coluna para cada status da OS: nenhuma ordem fica sem lugar no quadro.
const COLUNAS: Coluna[] = [
  {
    titulo: 'Aberta',
    status: ['open'],
    proximo: 'in_progress',
    textoBotao: 'Levar à oficina',
    cor: '#3b82f6',
    vazioTitulo: 'Nenhuma OS aberta',
    vazioTexto: 'Ordens abertas ainda não param a máquina.',
    icone: Clock,
  },
  {
    titulo: 'Na oficina',
    status: ['in_progress'],
    proximo: 'completed',
    textoBotao: 'Concluir OS',
    cor: '#f59e0b',
    vazioTitulo: 'Oficina vazia',
    vazioTexto: 'Nenhuma máquina em serviço.',
    icone: Wrench,
  },
  {
    titulo: 'Aguardando peças',
    status: ['waiting_parts'],
    proximo: 'in_progress',
    textoBotao: 'Retomar serviço',
    cor: '#f97316',
    vazioTitulo: 'Nada aguardando peça',
    vazioTexto: 'Serviços parados por falta de peça aparecem aqui.',
    icone: Package,
  },
  {
    titulo: 'Encerrada',
    status: ['completed', 'cancelled'],
    proximo: null,
    textoBotao: null,
    cor: '#10b981',
    vazioTitulo: 'Nenhuma OS encerrada',
    vazioTexto: 'Concluídas e canceladas ficam na aba Histórico.',
    icone: CheckCircle2,
  },
];

export const MaintenanceKanban: React.FC<MaintenanceKanbanProps> = ({
  orders,
  onUpdateStatus,
  onOpenClosingPanel,
  onGeneratePayable,
  onEdit,
  onDelete,
  isUpdatingStatus,
  podeEscrever = true,
  podeExcluir = true,
}) => {
  const [updatingId, setUpdatingId] = useState<string | null>(null);

  const mudarStatus = (order: any, proximo: StatusOS) => {
    if (proximo === 'completed') {
      // concluir pede custo final, data e leitura do medidor
      onOpenClosingPanel(order);
      return;
    }
    setUpdatingId(order.id);
    onUpdateStatus({ orderId: order.id, status: proximo });
  };

  // Só mostra as colunas que fazem sentido para o que foi carregado (aba Ativas x Histórico).
  const temEncerrada = orders.some((o) => ['completed', 'cancelled'].includes(statusOS(o.status)));
  const temAtiva = orders.some((o) => !['completed', 'cancelled'].includes(statusOS(o.status)));
  const colunas = COLUNAS.filter((c) =>
    c.proximo === null ? temEncerrada || !temAtiva : temAtiva || !temEncerrada
  );

  return (
    <div className="kanban-board animate-fade-in tauze-kanban-grid">
      {colunas.map((col) => {
        const colOrders = orders.filter((o) => col.status.includes(statusOS(o.status)));

        return (
          <div key={col.titulo} className="kanban-column tauze-kanban-column">
            <div className="kanban-column-header" style={{ borderBottomColor: col.cor }}>
              <h3>{col.titulo}</h3>
              <span className="kanban-badge" style={{ backgroundColor: col.cor }}>
                {colOrders.length}
              </span>
            </div>

            <div className="kanban-column-body">
              <AnimatePresence>
                {colOrders.length === 0 ? (
                  <div className="kanban-empty">
                    <EmptyState
                      title={col.vazioTitulo}
                      description={col.vazioTexto}
                      icon={col.icone}
                    />
                  </div>
                ) : (
                  colOrders.map((o) => {
                    const totalCost = Number(o.custo || 0);
                    const isUpdating = isUpdatingStatus && updatingId === o.id;
                    const st = statusOS(o.status);

                    return (
                      <motion.div
                        key={o.id}
                        initial={{ opacity: 0, y: 10 }}
                        animate={{ opacity: 1, y: 0 }}
                        exit={{ opacity: 0, scale: 0.95 }}
                        transition={{ duration: 0.2 }}
                        className="kanban-card tauze-kanban-card"
                      >
                        <div className="kanban-card-header">
                          <span className="kanban-asset-name">
                            {o.maquinas?.nome || 'Equipamento'}
                          </span>
                          <span
                            className={`kanban-type-badge ${tipoOS(o.tipo) === 'preventiva' ? 'preventiva' : 'corretiva'}`}
                          >
                            {rotuloTipoOS(o.tipo)}
                          </span>
                        </div>

                        <p className="kanban-desc">{o.descricao || 'Sem descrição'}</p>

                        <div className="kanban-meta">
                          <span className="kanban-date">
                            <Calendar size={12} />
                            {formatDateBR(o.data_inicio, 'Sem data')}
                          </span>
                          <span className="kanban-cost">
                            {totalCost.toLocaleString('pt-BR', {
                              style: 'currency',
                              currency: 'BRL',
                            })}
                          </span>
                        </div>

                        {(o.contas_pagar ||
                          (st === 'completed' &&
                            onGeneratePayable &&
                            Number(o.custo_pecas_externas || 0) + Number(o.custo_mao_obra || 0) >
                              0)) && (
                          <div style={{ margin: '6px 0 2px' }}>
                            {o.contas_pagar ? (
                              <ResumoTitulo titulo={o.contas_pagar} />
                            ) : (
                              <button
                                type="button"
                                onClick={() => onGeneratePayable?.(o)}
                                style={{
                                  border: '1px dashed hsl(var(--border))',
                                  background: 'transparent',
                                  color: 'hsl(var(--text-muted))',
                                  borderRadius: '12px',
                                  padding: '2px 10px',
                                  fontSize: '10px',
                                  fontWeight: 700,
                                  cursor: 'pointer',
                                }}
                                title="Gerar a conta a pagar das peças de fora e da mão de obra"
                              >
                                Gerar conta a pagar
                              </button>
                            )}
                          </div>
                        )}

                        <div className="kanban-footer">
                          <div className="kanban-actions">
                            <button
                              className="action-icon-btn edit"
                              onClick={() => onEdit(o)}
                              title={podeEscrever ? 'Abrir / editar' : 'Abrir'}
                            >
                              <Edit3 size={12} />
                            </button>
                            {podeExcluir && (
                              <button
                                className="action-icon-btn delete"
                                onClick={() => onDelete(o.id)}
                                title="Excluir"
                              >
                                <Trash2 size={12} />
                              </button>
                            )}
                            {podeEscrever && st === 'in_progress' && (
                              <button
                                className="action-icon-btn"
                                onClick={() => mudarStatus(o, 'waiting_parts')}
                                title="Parar: aguardando peças"
                                disabled={isUpdating}
                              >
                                <Package size={12} />
                              </button>
                            )}
                          </div>

                          {podeEscrever && col.proximo && (
                            <button
                              className="kanban-btn-next"
                              style={{ backgroundColor: col.cor }}
                              disabled={isUpdating}
                              onClick={() => mudarStatus(o, col.proximo!)}
                            >
                              {isUpdating ? (
                                <div className="kanban-spinner" />
                              ) : (
                                <>
                                  <span>{col.textoBotao}</span>
                                  <ArrowRight size={10} />
                                </>
                              )}
                            </button>
                          )}

                          {!col.proximo &&
                            (st === 'cancelled' ? (
                              <span className="kanban-status-done" style={{ color: '#94a3b8' }}>
                                <XCircle size={12} /> Cancelada
                              </span>
                            ) : (
                              <span className="kanban-status-done">
                                <CheckCircle2 size={12} /> Concluída
                                {o.data_fim ? ` em ${formatDateBR(o.data_fim)}` : ''}
                              </span>
                            ))}
                        </div>
                      </motion.div>
                    );
                  })
                )}
              </AnimatePresence>
            </div>
          </div>
        );
      })}
    </div>
  );
};
