import { quantia } from '../../../utils/format';
import React from 'react';
import { X, Filter, Check, Trees, Maximize, Activity, Calendar, Target, Zap } from 'lucide-react';
import { motion } from 'framer-motion';
import { createPortal } from 'react-dom';
import { FORRAGEIRAS_NOMES } from '../../../constants/livestock';
import { CampoNumero } from '../../../components/Form/CampoNumero';

interface PastureFilterModalProps {
  isOpen: boolean;
  onClose: () => void;
  filters: any;
  setFilters: (filters: any) => void;
}

export const PastureFilterModal: React.FC<PastureFilterModalProps> = ({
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
    { id: 'grazing', label: 'Pastejo', icon: Trees },
    { id: 'resting', label: 'Descanso', icon: Calendar },
    { id: 'degraded', label: 'Degradado', icon: Activity },
    { id: 'renovation', label: 'Reforma', icon: Check },
  ];

  // Usa a mesma lista centralizada do PastureForm (evita dessincronização)
  const capins = FORRAGEIRAS_NOMES;

  const toggleCapim = (capim: string) => {
    const newCapins = filters.capins?.includes(capim)
      ? filters.capins.filter((c: string) => c !== capim)
      : [...(filters.capins || []), capim];
    setFilters({ ...filters, capins: newCapins });
  };

  const handleClear = () => {
    setFilters({
      status: 'all',
      capins: [],
      minArea: 0,
      maxArea: 500,
      minUA: 0,
      maxUA: 100,
      needsFertilization: false,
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
                background: 'rgba(22, 163, 74, 0.1)',
                padding: '10px',
                borderRadius: '12px',
                color: '#16a34a',
              }}
            >
              <Trees size={20} />
            </div>
            <div>
              <h3>Filtros de Pastagem</h3>
              <p>Otimize a oferta de forragem e rotação.</p>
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
              Status de Manejo <Activity size={14} />
            </label>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '8px' }}>
              {statusOptions.map((s) => (
                <button
                  key={s.id}
                  style={{
                    padding: '12px 8px',
                    fontSize: '10px',
                    fontWeight: 800,
                    color: filters.status === s.id ? '#16a34a' : 'hsl(var(--text-muted))',
                    background: filters.status === s.id ? '#f0fdf4' : 'transparent',
                    borderRadius: '10px',
                    border: '1px solid',
                    borderColor: filters.status === s.id ? '#16a34a' : 'hsl(var(--border))',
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
              Variedades de Forrageiras <Zap size={14} />
            </label>
            <div className="tauze-tag-cloud">
              {capins.map((c) => (
                <button
                  key={c}
                  className={`tauze-tag-chip ${filters.capins?.includes(c) ? 'active' : ''}`}
                  onClick={() => toggleCapim(c)}
                  style={{
                    borderColor: filters.capins?.includes(c) ? '#16a34a' : 'hsl(var(--border))',
                    background: filters.capins?.includes(c) ? '#16a34a' : 'hsl(var(--bg-card))',
                    color: filters.capins?.includes(c) ? 'white' : 'hsl(var(--text-muted))',
                  }}
                >
                  {c}
                </button>
              ))}
            </div>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Área da Divisão (ha) <Maximize size={14} />
            </label>
            <div
              className="integrity-slider-container"
              style={{ padding: '20px', background: 'hsl(var(--bg-main))', borderRadius: '16px' }}
            >
              <div
                style={{
                  display: 'flex',
                  justifyContent: 'space-between',
                  alignItems: 'baseline',
                  marginBottom: '16px',
                }}
              >
                <span style={{ fontSize: '22px', fontWeight: 900, color: '#16a34a' }}>
                  {quantia(filters.maxArea)} ha
                </span>
                <span
                  style={{ fontSize: '10px', fontWeight: 700, color: 'hsl(var(--text-muted))' }}
                >
                  Extensão Máxima
                </span>
              </div>
              <input
                type="range"
                min="0"
                max="500"
                step="5"
                value={filters.maxArea}
                onChange={(e) => setFilters({ ...filters, maxArea: parseInt(e.target.value) })}
                style={{ width: '100%', accentColor: '#16a34a', height: '6px', cursor: 'pointer' }}
              />
            </div>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Capacidade de Suporte (UA/ha) <Target size={14} />
            </label>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: '12px' }}>
              <div className="filter-field">
                <label className="tauze-label" style={{ fontSize: '10px', marginBottom: '8px' }}>
                  Min UA
                </label>
                <CampoNumero
                  className="tauze-input"
                  value={Number.isFinite(filters.minUA) ? filters.minUA : ''}
                  onChange={(e) =>
                    setFilters({
                      ...filters,
                      minUA: e.target.value === '' ? 0 : parseFloat(e.target.value),
                    })
                  }
                />
              </div>
              <div className="filter-field">
                <label className="tauze-label" style={{ fontSize: '10px', marginBottom: '8px' }}>
                  Max UA
                </label>
                <CampoNumero
                  className="tauze-input"
                  value={Number.isFinite(filters.maxUA) ? filters.maxUA : ''}
                  onChange={(e) =>
                    setFilters({
                      ...filters,
                      maxUA: e.target.value === '' ? 100 : parseFloat(e.target.value),
                    })
                  }
                />
              </div>
            </div>
          </div>

          <div
            className="tauze-filter-section"
            style={{
              background: 'rgba(245, 158, 11, 0.05)',
              padding: '16px',
              borderRadius: '16px',
            }}
          >
            <div style={{ display: 'flex', alignItems: 'center', justifyContent: 'space-between' }}>
              <div style={{ display: 'flex', alignItems: 'center', gap: '10px' }}>
                <div style={{ color: '#f59e0b' }}>
                  <Calendar size={18} />
                </div>
                <span style={{ fontSize: '13px', fontWeight: 700, color: 'hsl(var(--text-main))' }}>
                  Necessita Adubação
                </span>
              </div>
              <input
                type="checkbox"
                checked={filters.needsFertilization}
                onChange={(e) => setFilters({ ...filters, needsFertilization: e.target.checked })}
                style={{ width: '20px', height: '20px', accentColor: '#f59e0b' }}
              />
            </div>
          </div>
        </div>

        <div className="tauze-sidebar-footer">
          <button className="glass-btn secondary" style={{ flex: 1 }} onClick={handleClear}>
            Limpar
          </button>
          <button
            className="primary-btn"
            style={{ flex: 1, background: '#16a34a' }}
            onClick={onClose}
          >
            Aplicar
          </button>
        </div>
      </motion.div>
    </div>,
    document.body
  );
};
