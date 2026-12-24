import { quantia } from '../../../utils/format';
import React from 'react';
import { X, Filter, Check, Tag, Scale, Activity, Beef, Layers, Flag } from 'lucide-react';
import { motion } from 'framer-motion';
import { createPortal } from 'react-dom';
import { useQuery } from '@tanstack/react-query';
import { supabase } from '../../../lib/supabase';
import { useTenantFarm } from '../../../contexts/TenantContext';
import { CampoNumero } from '../../../components/Form/CampoNumero';

interface AnimalFilterModalProps {
  isOpen: boolean;
  onClose: () => void;
  filters: any;
  setFilters: (filters: any) => void;
}

export const AnimalFilterModal: React.FC<AnimalFilterModalProps> = ({
  isOpen,
  onClose,
  filters,
  setFilters,
}) => {
  const { activeTenantId, activeFarmId, isGlobalMode } = useTenantFarm();

  // Raças do cadastro do tenant (antes: lista fixa que não batia com a gravada nos animais)
  const { data: racas = [] } = useQuery({
    queryKey: ['animal-filter-racas', activeTenantId],
    enabled: isOpen && !!activeTenantId,
    staleTime: 5 * 60_000,
    queryFn: async () => {
      const { data } = await supabase
        .from('categorias_sistema')
        .select('nome')
        .eq('tenant_id', activeTenantId)
        .eq('modulo', 'racas')
        .eq('is_active', true)
        .order('nome');
      return ((data ?? []) as { nome: string }[]).map((r) => r.nome);
    },
  });

  const { data: lotes = [] } = useQuery({
    queryKey: ['animal-filter-lotes', activeTenantId, isGlobalMode ? null : activeFarmId],
    enabled: isOpen && !!activeTenantId,
    staleTime: 60_000,
    queryFn: async () => {
      let q = supabase
        .from('lotes')
        .select('id, nome')
        .eq('tenant_id', activeTenantId)
        .is('deleted_at', null)
        .order('nome');
      if (!isGlobalMode && activeFarmId) {
        q = q.eq('fazenda_id', activeFarmId);
      }
      const { data } = await q;
      return (data ?? []) as { id: string; nome: string }[];
    },
  });

  if (!isOpen) {
    return null;
  }

  // Raças já selecionadas que não estão mais no cadastro continuam visíveis (e removíveis)
  const racasVisiveis = Array.from(new Set([...racas, ...(filters.racas as string[])]));
  const statusOpcoes = [
    { id: 'all', label: 'Todos' },
    { id: 'ATIVO', label: 'Ativo' },
    { id: 'QUARENTENA', label: 'Quarentena' },
    { id: 'A_CHEGAR', label: 'A chegar' },
    { id: 'EM_EMBARQUE', label: 'Em embarque' },
    { id: 'EM_TRANSITO', label: 'Em trânsito' },
    { id: 'VENDIDO', label: 'Vendido' },
    { id: 'ABATIDO', label: 'Abatido' },
    { id: 'MORTO', label: 'Morto' },
    { id: 'DESCARTADO', label: 'Descartado' },
    { id: 'EXTRAVIADO', label: 'Roubo / extravio' },
    { id: 'TRANSFERIDO', label: 'Transferido' },
  ];
  const sexos = [
    { id: 'M', label: 'Machos' },
    { id: 'F', label: 'Fêmeas' },
  ];

  const toggleRaca = (raca: string) => {
    const newRacas = filters.racas.includes(raca)
      ? filters.racas.filter((r: string) => r !== raca)
      : [...filters.racas, raca];
    setFilters({ ...filters, racas: newRacas });
  };

  const handleClear = () => {
    setFilters({
      status: 'all',
      sexo: 'all',
      lote: 'all',
      racas: [],
      minWeight: 0,
      maxWeight: 0,
      idadeMin: 0,
      idadeMax: 0,
      semLote: false,
      semPasto: false,
      semPesagemDias: 0,
      origem: 'all',
      finalidade: 'all',
      sanidadeOk: false,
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
                background: 'hsl(var(--brand) / 0.1)',
                padding: '10px',
                borderRadius: '12px',
                color: 'hsl(var(--brand))',
              }}
            >
              <Filter size={20} />
            </div>
            <div>
              <h3>Filtros do Rebanho</h3>
              <p>Refine a busca por critérios zootécnicos.</p>
            </div>
          </div>
          <button className="icon-btn-secondary" style={{ padding: '8px' }} onClick={onClose}>
            <X size={20} />
          </button>
        </div>

        <div className="tauze-sidebar-body">
          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Situação do Animal <Flag size={14} />
            </label>
            <select
              className="tauze-input"
              aria-label="Situação do animal"
              value={filters.status}
              onChange={(e) => setFilters({ ...filters, status: e.target.value })}
            >
              {statusOpcoes.map((o) => (
                <option key={o.id} value={o.id}>
                  {o.label}
                </option>
              ))}
            </select>
            <span style={{ fontSize: '11px', color: 'hsl(var(--text-muted))' }}>
              Escolher uma situação aqui substitui o grupo da aba selecionada.
            </span>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Lote <Layers size={14} />
            </label>
            <select
              className="tauze-input"
              aria-label="Lote"
              value={filters.lote}
              onChange={(e) => setFilters({ ...filters, lote: e.target.value })}
            >
              <option value="all">Todos os lotes</option>
              {lotes.map((l) => (
                <option key={l.id} value={l.id}>
                  {l.nome}
                </option>
              ))}
            </select>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Status Sanitário <Activity size={14} />
            </label>
            <label className="checkbox-item-premium">
              <input
                type="checkbox"
                checked={filters.sanidadeOk}
                onChange={(e) => setFilters({ ...filters, sanidadeOk: e.target.checked })}
              />
              <span className="checkbox-label">Somente aptos a embarque (sem carência)</span>
              <div className="checkbox-visual">
                <Check size={12} />
              </div>
            </label>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Peso Mínimo (kg) <Scale size={14} />
            </label>
            <div className="integrity-slider-container">
              <div className="slider-header">
                <span className="slider-value">{quantia(filters.minWeight)} kg</span>
                <span className="slider-hint">Filtro de Engorda</span>
              </div>
              <input
                type="range"
                min="0"
                max="800"
                step="50"
                value={filters.minWeight}
                onChange={(e) => setFilters({ ...filters, minWeight: parseInt(e.target.value) })}
                className="tauze-range-slider"
              />
            </div>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">Localização e idade</label>
            <label className="checkbox-item-premium">
              <input
                type="checkbox"
                checked={!!filters.semLote}
                onChange={(e) => setFilters({ ...filters, semLote: e.target.checked })}
              />
              <span className="checkbox-label">Sem lote</span>
              <div className="checkbox-visual">
                <Check size={12} />
              </div>
            </label>
            <label className="checkbox-item-premium">
              <input
                type="checkbox"
                checked={!!filters.semPasto}
                onChange={(e) => setFilters({ ...filters, semPasto: e.target.checked })}
              />
              <span className="checkbox-label">Sem pasto</span>
              <div className="checkbox-visual">
                <Check size={12} />
              </div>
            </label>
            <div style={{ display: 'flex', gap: '8px' }}>
              <CampoNumero
                casas={0}
                className="tauze-input"
                min={0}
                placeholder="Idade mín. (meses)"
                aria-label="Idade mínima em meses"
                value={filters.idadeMin || ''}
                onChange={(e) => setFilters({ ...filters, idadeMin: Number(e.target.value) || 0 })}
              />
              <CampoNumero
                casas={0}
                className="tauze-input"
                min={0}
                placeholder="Idade máx. (meses)"
                aria-label="Idade máxima em meses"
                value={filters.idadeMax || ''}
                onChange={(e) => setFilters({ ...filters, idadeMax: Number(e.target.value) || 0 })}
              />
            </div>
            <div style={{ display: 'flex', gap: '8px' }}>
              <CampoNumero
                className="tauze-input"
                min={0}
                placeholder="Peso máx. (kg)"
                aria-label="Peso máximo em kg"
                value={filters.maxWeight || ''}
                onChange={(e) => setFilters({ ...filters, maxWeight: Number(e.target.value) || 0 })}
              />
              <CampoNumero
                casas={0}
                className="tauze-input"
                min={0}
                placeholder="Sem pesar há (dias)"
                aria-label="Sem pesagem há N dias"
                value={filters.semPesagemDias || ''}
                onChange={(e) =>
                  setFilters({ ...filters, semPesagemDias: Number(e.target.value) || 0 })
                }
              />
            </div>
            <select
              className="tauze-input"
              aria-label="Origem"
              value={filters.origem || 'all'}
              onChange={(e) => setFilters({ ...filters, origem: e.target.value })}
            >
              <option value="all">Qualquer origem</option>
              <option value="Nascido">Nascido na fazenda</option>
              <option value="Comprado">Comprado</option>
              <option value="Doação">Doação</option>
            </select>
            <select
              className="tauze-input"
              aria-label="Finalidade"
              value={filters.finalidade || 'all'}
              onChange={(e) => setFilters({ ...filters, finalidade: e.target.value })}
            >
              <option value="all">Qualquer finalidade</option>
              <option value="Corte">Corte</option>
              <option value="Reprodução">Reprodução</option>
              <option value="Leite">Leite</option>
            </select>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Raças Predominantes <Beef size={14} />
            </label>
            <div className="tauze-tag-cloud">
              {racasVisiveis.length === 0 && (
                <span style={{ fontSize: '12px', color: 'hsl(var(--text-muted))' }}>
                  Nenhuma raça cadastrada.
                </span>
              )}
              {racasVisiveis.map((raca) => (
                <button
                  key={raca}
                  className={`tauze-tag-chip ${filters.racas.includes(raca) ? 'active' : ''}`}
                  onClick={() => toggleRaca(raca)}
                >
                  {raca}
                  {filters.racas.includes(raca) && <Check size={12} />}
                </button>
              ))}
            </div>
          </div>

          <div className="tauze-filter-section">
            <label className="tauze-filter-label">
              Sexo <Tag size={14} />
            </label>
            <div className="tauze-segmented-control">
              <button
                className={`segment-item ${filters.sexo === 'all' ? 'active' : ''}`}
                onClick={() => setFilters({ ...filters, sexo: 'all' })}
              >
                Todos
              </button>
              {sexos.map((s) => (
                <button
                  key={s.id}
                  className={`segment-item ${filters.sexo === s.id ? 'active' : ''}`}
                  onClick={() => setFilters({ ...filters, sexo: s.id })}
                >
                  {s.label}
                </button>
              ))}
            </div>
          </div>
        </div>

        <div className="tauze-sidebar-footer">
          <button className="glass-btn secondary" style={{ flex: 1 }} onClick={handleClear}>
            Limpar
          </button>
          <button className="primary-btn" style={{ flex: 1 }} onClick={onClose}>
            Filtrar rebanho
          </button>
        </div>
      </motion.div>

      <style>{`
        .checkbox-item-premium {
          display: flex;
          align-items: center;
          justify-content: space-between;
          padding: 16px 20px;
          background: hsl(var(--bg-main));
          border: 1px solid hsl(var(--border));
          border-radius: 16px;
          cursor: pointer;
          transition: all 0.2s;
        }

        .checkbox-item-premium:hover {
          border-color: hsl(var(--brand));
          background: hsl(var(--brand) / 0.02);
        }

        .checkbox-item-premium input {
          display: none;
        }

        .checkbox-label {
          font-size: 14px;
          font-weight: 700;
          color: hsl(var(--text-main));
        }

        .checkbox-visual {
          width: 24px;
          height: 24px;
          border-radius: 8px;
          border: 2px solid hsl(var(--border-strong));
          display: flex;
          align-items: center;
          justify-content: center;
          color: transparent;
          transition: all 0.2s;
        }

        .checkbox-item-premium input:checked + .checkbox-label + .checkbox-visual {
          background: hsl(var(--brand));
          border-color: hsl(var(--brand));
          color: white;
          box-shadow: 0 4px 10px hsl(var(--brand) / 0.3);
        }

        .integrity-slider-container {
          padding: 24px;
          background: hsl(var(--bg-main));
          border: 1px solid hsl(var(--border));
          border-radius: 20px;
        }

        .slider-header {
          display: flex;
          justify-content: space-between;
          align-items: baseline;
          margin-bottom: 20px;
        }

        .slider-value {
          font-size: 32px;
          font-weight: 950;
          color: hsl(var(--brand));
          letter-spacing: -0.04em;
        }

        .slider-hint {
          font-size: 11px;
          font-weight: 800;
          color: hsl(var(--text-muted));
        }

        .tauze-range-slider {
          -webkit-appearance: none;
          width: 100%;
          height: 8px;
          border-radius: 4px;
          background: hsl(var(--border));
          outline: none;
          padding: 0;
          margin: 0;
        }

        .tauze-range-slider::-webkit-slider-thumb {
          -webkit-appearance: none;
          appearance: none;
          width: 24px;
          height: 24px;
          border-radius: 50%;
          background: hsl(var(--bg-card));
          border: 3px solid hsl(var(--brand));
          cursor: pointer;
          box-shadow: 0 4px 10px rgba(0,0,0,0.1);
          transition: 0.2s;
        }

        .tauze-range-slider::-webkit-slider-thumb:hover {
          transform: scale(1.1);
          box-shadow: 0 0 0 8px hsl(var(--brand) / 0.1);
        }

        .tauze-segmented-control {
          display: flex;
          background: hsl(var(--bg-main));
          padding: 6px;
          border-radius: 16px;
          gap: 6px;
          border: 1px solid hsl(var(--border));
        }

        .segment-item {
          flex: 1;
          padding: 12px;
          font-size: 12px;
          font-weight: 800;
          color: hsl(var(--text-muted));
          border-radius: 12px;
          transition: all 0.2s;
        }

        .segment-item.active {
          background: hsl(var(--bg-card));
          color: hsl(var(--brand));
          box-shadow: var(--shadow-md);
        }

        .icon-btn-secondary {
          background: hsl(var(--bg-main));
          border: 1px solid hsl(var(--border));
          color: hsl(var(--text-muted));
          border-radius: 10px;
          display: flex;
          align-items: center;
          justify-content: center;
          transition: 0.2s;
        }

        .icon-btn-secondary:hover {
          background: hsl(var(--bg-card));
          color: hsl(var(--danger));
          border-color: hsl(var(--danger) / 0.3);
        }
      `}</style>
    </div>,
    document.body
  );
};
