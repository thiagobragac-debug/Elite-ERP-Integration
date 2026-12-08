import React from 'react';
import {
  X,
  Filter,
  Check,
  Scale,
  TrendingUp,
  Calendar,
  AlertCircle,
  Target,
  History,
} from 'lucide-react';
import { motion } from 'framer-motion';
import { createPortal } from 'react-dom';
import { DateInput } from '../../../components/Form/DateInput';
import { GMD_THRESHOLDS } from '../../../utils/zootecnia';

interface WeightFilterModalProps {
  isOpen: boolean;
  onClose: () => void;
  filters: any;
  setFilters: (filters: any) => void;
}

export const WeightFilterModal: React.FC<WeightFilterModalProps> = ({
  isOpen,
  onClose,
  filters,
  setFilters,
}) => {
  if (!isOpen) {
    return null;
  }

  // Limiares únicos (utils/zootecnia): alto ≥ 0,8 · médio 0,4–0,8 · baixo < 0,4 kg/dia
  const performanceLevels = [
    { id: 'all', label: 'Todos os níveis', color: '#64748b' },
    {
      id: 'high',
      label: `Alto ganho (≥ ${GMD_THRESHOLDS.high.toFixed(1)} kg/dia)`,
      color: '#10b981',
    },
    {
      id: 'medium',
      label: `Médio (${GMD_THRESHOLDS.medium.toFixed(1)} – ${GMD_THRESHOLDS.high.toFixed(1)} kg/dia)`,
      color: '#f59e0b',
    },
    {
      id: 'low',
      label: `Baixo ganho (< ${GMD_THRESHOLDS.medium.toFixed(1)} kg/dia)`,
      color: '#ef4444',
    },
  ];

  const handleClear = () => {
    setFilters({
      minWeight: 0,
      maxWeight: 1000,
      dateStart: '',
      dateEnd: '',
      performanceLevel: 'all',
      daysSinceLastWeighing: 0,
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
                background: 'rgba(59, 130, 246, 0.1)',
                padding: '10px',
                borderRadius: '12px',
                color: '#3b82f6',
              }}
            >
              <Scale size={20} />
            </div>
            <div>
              <h3>Filtros de Pesagem</h3>
              <p>Monitore o GMD e performance individual.</p>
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
              Nível de Performance (GMD) <TrendingUp size={14} />
            </label>
            <p style={{ fontSize: '11px', color: 'hsl(var(--text-muted))', margin: '0 0 8px' }}>
              O GMD é calculado após a busca; este filtro refina os registros da página exibida.
            </p>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr', gap: '8px' }}>
              {performanceLevels.map((level) => (
                <button
                  key={level.id}
                  style={{
                    padding: '12px 16px',
                    fontSize: '11px',
                    fontWeight: 800,
                    color:
                      filters.performanceLevel === level.id ? 'white' : 'hsl(var(--text-muted))',
                    background:
                      filters.performanceLevel === level.id ? level.color : 'hsl(var(--bg-card))',
                    borderRadius: '12px',
                    border: '1px solid',
                    borderColor:
                      filters.performanceLevel === level.id ? level.color : 'hsl(var(--border))',
                    cursor: 'pointer',
                    display: 'flex',
                    alignItems: 'center',
                    justifyContent: 'space-between',
                  }}
                  onClick={() => setFilters({ ...filters, performanceLevel: level.id })}
                >
                  <span>{level.label}</span>
                  {filters.performanceLevel === level.id && <Check size={14} />}
                </button>
              ))}
            </div>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Faixa de Peso (kg) <Target size={14} />
            </label>
            <div
              className="integrity-slider-container"
              style={{
                padding: '20px',
                background: 'hsl(var(--bg-main))',
                borderRadius: '16px',
                display: 'flex',
                flexDirection: 'column',
                gap: '20px',
              }}
            >
              <div>
                <label
                  style={{
                    fontSize: '10px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                    textTransform: 'uppercase',
                    marginBottom: '8px',
                    display: 'block',
                  }}
                >
                  Peso Mínimo
                </label>
                <div
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'baseline',
                    marginBottom: '8px',
                  }}
                >
                  <span style={{ fontSize: '18px', fontWeight: 900, color: '#3b82f6' }}>
                    {filters.minWeight} kg
                  </span>
                </div>
                <input
                  type="range"
                  min="0"
                  max="500"
                  step="5"
                  value={filters.minWeight}
                  onChange={(e) => setFilters({ ...filters, minWeight: parseInt(e.target.value) })}
                  style={{
                    width: '100%',
                    accentColor: '#3b82f6',
                    height: '6px',
                    cursor: 'pointer',
                  }}
                />
              </div>

              <div>
                <label
                  style={{
                    fontSize: '10px',
                    fontWeight: 800,
                    color: 'hsl(var(--text-muted))',
                    textTransform: 'uppercase',
                    marginBottom: '8px',
                    display: 'block',
                  }}
                >
                  Peso Máximo
                </label>
                <div
                  style={{
                    display: 'flex',
                    justifyContent: 'space-between',
                    alignItems: 'baseline',
                    marginBottom: '8px',
                  }}
                >
                  <span style={{ fontSize: '18px', fontWeight: 900, color: '#3b82f6' }}>
                    {filters.maxWeight >= 1000 ? 'Sem limite' : `${filters.maxWeight} kg`}
                  </span>
                </div>
                <input
                  type="range"
                  min="0"
                  max="1000"
                  step="10"
                  value={filters.maxWeight}
                  onChange={(e) => setFilters({ ...filters, maxWeight: parseInt(e.target.value) })}
                  style={{
                    width: '100%',
                    accentColor: '#3b82f6',
                    height: '6px',
                    cursor: 'pointer',
                  }}
                />
              </div>
            </div>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Período da Pesagem <Calendar size={14} />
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

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Check-up de Manejo <History size={14} />
            </label>
            <div
              style={{
                padding: '16px',
                background: 'rgba(239, 68, 68, 0.05)',
                borderRadius: '16px',
              }}
            >
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  justifyContent: 'space-between',
                  marginBottom: '12px',
                }}
              >
                <span style={{ fontSize: '12px', fontWeight: 700, color: '#1e293b' }}>
                  Animais sem pesagem há
                </span>
                <span style={{ fontSize: '14px', fontWeight: 900, color: '#ef4444' }}>
                  {filters.daysSinceLastWeighing > 0
                    ? `${filters.daysSinceLastWeighing}+ dias`
                    : 'Desligado'}
                </span>
              </div>
              <input
                type="range"
                min="0"
                max="120"
                step="15"
                value={filters.daysSinceLastWeighing}
                onChange={(e) =>
                  setFilters({ ...filters, daysSinceLastWeighing: parseInt(e.target.value) })
                }
                style={{ width: '100%', accentColor: '#ef4444', height: '4px', cursor: 'pointer' }}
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
            style={{ flex: 1, background: '#3b82f6' }}
            onClick={onClose}
          >
            APLICAR
          </button>
        </div>
      </motion.div>
    </div>,
    document.body
  );
};
