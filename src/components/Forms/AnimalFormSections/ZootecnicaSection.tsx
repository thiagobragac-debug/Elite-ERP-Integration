import React from 'react';
import { Beef } from 'lucide-react';
import { SearchableSelect } from '../SearchableSelect';
import { getTodayStr } from '../../../utils/date';

interface ZootecnicaSectionProps {
  formData: any;
  setFormData: (data: any) => void;
  categorias: any[];
  categoriaEditadaManualmente: boolean;
  handleCategoriaChange: (val: string) => void;
  /** REB-22: volta a categoria ao cálculo automático (idade, sexo, peso). */
  onVoltarAutomatico?: () => void;
  /** V-18: fêmea em idade de vaca, sem parto registrado. */
  semParto?: boolean;
  jaPariu?: boolean;
  onJaPariu?: (v: boolean) => void;
  /** Categoria em que ela fica até o primeiro parto (Novilha, nos bovinos). */
  categoriaSemParto?: string;
}

export const ZootecnicaSection: React.FC<ZootecnicaSectionProps> = ({
  formData,
  setFormData,
  categorias,
  categoriaEditadaManualmente,
  handleCategoriaChange,
  onVoltarAutomatico,
  semParto,
  jaPariu,
  onJaPariu,
  categoriaSemParto,
}) => {
  return (
    <div className="tauze-input-grid grid-col-2">
      <div className="tauze-field-group">
        <label className="tauze-label" style={{ gap: '6px' }}>
          <Beef size={14} /> Categoria
          {!categoriaEditadaManualmente && formData.idade_meses ? (
            <span
              style={{
                fontSize: '10px',
                color: 'hsl(var(--brand))',
                background: 'hsl(var(--brand)/0.1)',
                padding: '1px 6px',
                borderRadius: '10px',
              }}
            >
              Auto-Sugerida
            </span>
          ) : categoriaEditadaManualmente ? (
            <span
              style={{
                fontSize: '10px',
                color: '#10b981',
                background: 'rgba(16,185,129,0.1)',
                padding: '1px 6px',
                borderRadius: '10px',
              }}
            >
              Manual
            </span>
          ) : null}
          {categoriaEditadaManualmente && onVoltarAutomatico ? (
            <button
              type="button"
              onClick={onVoltarAutomatico}
              style={{
                fontSize: '10px',
                background: 'none',
                border: 'none',
                textDecoration: 'underline',
                cursor: 'pointer',
                color: 'hsl(var(--brand))',
              }}
            >
              Voltar ao automático
            </button>
          ) : null}
        </label>
        <SearchableSelect
          value={formData.categoria}
          onChange={handleCategoriaChange}
          options={[
            { value: '', label: 'Selecionar Categoria...' },
            ...categorias.map((c) => ({ value: c.nome, label: c.nome })),
          ]}
          creatable={true}
        />
        {semParto && onJaPariu && (
          <>
            <label style={{ display: 'flex', gap: 8, alignItems: 'center', fontSize: 13 }}>
              <input
                type="checkbox"
                style={{ width: 16, height: 16, flex: 'none' }}
                checked={!!jaPariu}
                onChange={(e) => onJaPariu(e.target.checked)}
              />
              Já pariu antes de entrar no sistema
            </label>
            {!jaPariu && categoriaSemParto && formData.categoria === categoriaSemParto && (
              <small style={{ color: 'hsl(var(--text-muted))' }}>
                Sem parto registrado: fica como {categoriaSemParto.toLowerCase()} até o primeiro
                parto.
              </small>
            )}
          </>
        )}
      </div>

      <div className="tauze-field-group">
        <label className="tauze-label">
          <Beef size={14} /> Finalidade
        </label>
        <SearchableSelect
          value={formData.finalidade}
          onChange={(val: any) => setFormData({ ...formData, finalidade: val })}
          options={[
            { value: '', label: 'Selecionar...' },
            { value: 'Corte', label: 'Corte' },
            { value: 'Leite', label: 'Leite' },
            { value: 'Reprodução', label: 'Reprodução' },
            { value: 'Trabalho', label: 'Trabalho / Tração' },
            { value: 'Exposição', label: 'Exposição / Show' },
            { value: 'Descarte', label: 'Descarte' },
          ]}
        />
      </div>

      {formData.sexo === 'M' && (
        <>
          <div className="tauze-field-group">
            <label className="tauze-label">
              <Beef size={14} /> Condição reprodutiva
            </label>
            <SearchableSelect
              value={formData.castrado ? 'castrado' : 'inteiro'}
              onChange={(val: any) =>
                setFormData({
                  ...formData,
                  castrado: val === 'castrado',
                  data_castracao: val === 'castrado' ? formData.data_castracao : '',
                })
              }
              options={[
                { value: 'inteiro', label: 'Inteiro' },
                { value: 'castrado', label: 'Castrado' },
              ]}
            />
          </div>
          {formData.castrado && (
            <div className="tauze-field-group">
              <label className="tauze-label">
                <Beef size={14} /> Data da castração (opcional)
              </label>
              <input
                type="date"
                className="tauze-input"
                value={formData.data_castracao || ''}
                max={getTodayStr()}
                onChange={(e) => setFormData({ ...formData, data_castracao: e.target.value })}
              />
            </div>
          )}
        </>
      )}
    </div>
  );
};
