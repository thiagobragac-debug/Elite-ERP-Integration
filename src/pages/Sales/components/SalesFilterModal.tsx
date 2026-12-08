import React from 'react';
import { X, Filter, Check, Tag, TrendingUp, Calendar, Clock, Ban } from 'lucide-react';
import { motion } from 'framer-motion';
import { createPortal } from 'react-dom';
import { DateInput } from '../../../components/Form/DateInput';

interface SalesFilterModalProps {
  isOpen: boolean;
  onClose: () => void;
  filters: any;
  setFilters: (filters: any) => void;
}

export const SalesFilterModal: React.FC<SalesFilterModalProps> = ({
  isOpen,
  onClose,
  filters,
  setFilters,
}) => {
  if (!isOpen) {
    return null;
  }

  const statusOptions = [
    { id: 'all', label: 'Todos', icon: Filter },
    { id: 'pending', label: 'Pendentes', icon: Clock },
    { id: 'delivered', label: 'Entregues', icon: Check },
    { id: 'canceled', label: 'Cancelados', icon: Ban },
  ];

  const handleClear = () => {
    setFilters({
      status: 'all',
      dateStart: '',
      dateEnd: '',
    });
  };

  return createPortal(
    <div
      className="tauze-sidebar-overlay"
      onMouseDown={(e) => {
        if (e.target === e.currentTarget) {
          onClose();
        }
      }}
    >
      <motion.div
        initial={{ x: '100%' }}
        animate={{ x: 0 }}
        exit={{ x: '100%' }}
        transition={{ type: 'spring', damping: 25, stiffness: 200 }}
        className="tauze-sidebar-modal"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="tauze-sidebar-header">
          <div
            className="header-content"
            style={{ display: 'flex', alignItems: 'center', gap: '16px' }}
          >
            <div
              className="icon-wrapper primary"
              style={{
                background: 'rgba(16, 163, 74, 0.1)',
                padding: '10px',
                borderRadius: '12px',
                color: '#10a34a',
              }}
            >
              <TrendingUp size={20} />
            </div>
            <div>
              <h3>Filtros de Pedidos</h3>
              <p>Situação e período do pedido.</p>
            </div>
          </div>
          <button
            style={{
              color: '#94a3b8',
              background: 'rgba(255,255,255,0.05)',
              border: 'none',
              borderRadius: '8px',
              padding: '8px',
              cursor: 'pointer',
            }}
            onClick={onClose}
          >
            <X size={20} />
          </button>
        </div>

        <div className="tauze-sidebar-body">
          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Situação do Pedido <Tag size={14} />
            </label>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '8px' }}>
              {statusOptions.map((s) => (
                <button
                  key={s.id}
                  style={{
                    padding: '12px 8px',
                    fontSize: '10px',
                    fontWeight: 800,
                    color: filters.status === s.id ? '#10a34a' : 'hsl(var(--text-muted))',
                    background: filters.status === s.id ? '#f0fdf4' : 'transparent',
                    borderRadius: '10px',
                    border: '1px solid',
                    borderColor: filters.status === s.id ? '#10a34a' : 'hsl(var(--border))',
                    cursor: 'pointer',
                    display: 'flex',
                    alignItems: 'center',
                    gap: '6px',
                  }}
                  onClick={() => setFilters({ ...filters, status: s.id })}
                >
                  <s.icon size={12} />
                  {s.label}
                </button>
              ))}
            </div>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Data do Pedido <Calendar size={14} />
            </label>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '12px' }}>
              <DateInput
                type="date"
                className="tauze-input"
                value={filters.dateStart}
                onChange={(e) => setFilters({ ...filters, dateStart: e.target.value })}
              />
              <DateInput
                type="date"
                className="tauze-input"
                value={filters.dateEnd}
                onChange={(e) => setFilters({ ...filters, dateEnd: e.target.value })}
              />
            </div>
          </div>
        </div>

        <div className="tauze-sidebar-footer">
          <button className="glass-btn secondary" style={{ flex: 1 }} onClick={handleClear}>
            LIMPAR
          </button>
          <button
            className="primary-btn"
            style={{ flex: 1, background: '#10a34a' }}
            onClick={onClose}
          >
            FECHAR
          </button>
        </div>
      </motion.div>
    </div>,
    document.body
  );
};
