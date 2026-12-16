import React from 'react';
import { X, Filter, Check, Star } from 'lucide-react';
import { motion, AnimatePresence } from 'framer-motion';
import { createPortal } from 'react-dom';
import { TAGS_RELATORIOS } from '../catalogo';

interface ReportFilterModalProps {
  isOpen: boolean;
  onClose: () => void;
  filters: any;
  setFilters: (filters: any) => void;
}

export const ReportFilterModal: React.FC<ReportFilterModalProps> = ({
  isOpen,
  onClose,
  filters,
  setFilters,
}) => {
  if (!isOpen) {
    return null;
  }

  const toggleTag = (tag: string) => {
    const newTags = filters.tags.includes(tag)
      ? filters.tags.filter((t: string) => t !== tag)
      : [...filters.tags, tag];
    setFilters({ ...filters, tags: newTags });
  };

  const handleClear = () => {
    setFilters({
      tags: [],
      onlyFavorites: false,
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
                background: 'rgba(16, 185, 129, 0.1)',
                padding: '10px',
                borderRadius: '12px',
                color: '#10b981',
              }}
            >
              <Filter size={20} />
            </div>
            <div>
              <h3>Filtros Avançados</h3>
              <p>Refine a lista de relatórios.</p>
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
              Preferências <Star size={14} />
            </label>
            <div className="filter-options">
              <label
                className="checkbox-item"
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: '12px',
                  cursor: 'pointer',
                  padding: '16px',
                  background: 'hsl(var(--bg-main))',
                  borderRadius: '12px',
                  border: '1.5px solid transparent',
                }}
              >
                <input
                  type="checkbox"
                  checked={filters.onlyFavorites}
                  onChange={(e) => setFilters({ ...filters, onlyFavorites: e.target.checked })}
                  style={{ width: '20px', height: '20px', accentColor: '#10b981' }}
                />
                <span style={{ fontSize: '14px', fontWeight: 700, color: '#1e293b' }}>
                  Apenas Favoritos
                </span>
              </label>
            </div>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">Assunto</label>
            <div className="tauze-tag-cloud">
              {TAGS_RELATORIOS.map((tag) => (
                <button
                  key={tag}
                  className={`tauze-tag-chip ${filters.tags.includes(tag) ? 'active' : ''}`}
                  onClick={() => toggleTag(tag)}
                >
                  {tag}
                  {filters.tags.includes(tag) && <Check size={12} />}
                </button>
              ))}
            </div>
          </div>
        </div>

        <div className="tauze-sidebar-footer">
          <button className="glass-btn secondary" style={{ flex: 1 }} onClick={handleClear}>
            LIMPAR TUDO
          </button>
          <button className="primary-btn" style={{ flex: 1 }} onClick={onClose}>
            APLICAR FILTROS
          </button>
        </div>
      </motion.div>
    </div>,
    document.body
  );
};
