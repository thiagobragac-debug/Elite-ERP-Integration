import React from 'react';
import { Beef } from 'lucide-react';
import { SearchableSelect } from '../SearchableSelect';
import { getTodayStr } from '../../../utils/date';
import { nomeDoPapel, papeisPossiveis } from '../../../utils/haras';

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
  /** Tropa: função, peão responsável e registro no lugar da finalidade do gado. */
  camposDaTropa?: boolean;
  /** Haras contratado: pergunta se o cavalo é de Lida ou de Criação. */
  comHaras?: boolean;
}

/** Função do animal de tropa. "Reprodução" é a que faz do macho inteiro um garanhão. */
const FUNCOES_DA_TROPA = ['Lida', 'Passeio', 'Esporte', 'Tração', 'Reprodução'];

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
  camposDaTropa = false,
  comHaras = false,
}) => {
  const papeis = papeisPossiveis(formData);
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

      {camposDaTropa ? (
        <>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="animal-funcao">
              Função
            </label>
            <select
              id="animal-funcao"
              className="tauze-input"
              value={formData.funcao}
              onChange={(e) =>
                setFormData({
                  ...formData,
                  funcao: e.target.value,
                  finalidade: e.target.value === 'Reprodução' ? 'Reprodução' : 'Trabalho',
                  // sugestão: quem não escolheu ainda segue a função
                  ...(comHaras && !formData.haras_uso && e.target.value === 'Reprodução'
                    ? { haras_uso: 'criacao' }
                    : {}),
                })
              }
            >
              <option value="">Selecionar...</option>
              {FUNCOES_DA_TROPA.map((f) => (
                <option key={f} value={f}>
                  {f}
                </option>
              ))}
            </select>
          </div>
          {comHaras && (
            <div className="tauze-field-group">
              <label className="tauze-label" htmlFor="animal-haras-uso">
                Fica em
              </label>
              <select
                id="animal-haras-uso"
                className="tauze-input"
                value={formData.haras_uso || ''}
                onChange={(e) => setFormData({ ...formData, haras_uso: e.target.value })}
              >
                {!formData.haras_uso && <option value="">Junto da mãe; sem mãe, na Lida</option>}
                <option value="lida">Lida (conta na tropa do plano)</option>
                <option value="criacao">Criação (conta no Haras)</option>
              </select>
            </div>
          )}
          {comHaras && formData.haras_uso === 'criacao' && (
            <>
              {papeis.length > 0 && (
                <div className="tauze-field-group">
                  <label className="tauze-label" htmlFor="animal-haras-papel">
                    Papel no plantel
                  </label>
                  <select
                    id="animal-haras-papel"
                    className="tauze-input"
                    value={papeis.includes(formData.haras_papel) ? formData.haras_papel : ''}
                    onChange={(e) => setFormData({ ...formData, haras_papel: e.target.value })}
                  >
                    <option value="">Automático, pela idade e pelo sexo</option>
                    {papeis.map((p) => (
                      <option key={p} value={p}>
                        {nomeDoPapel(p)}
                      </option>
                    ))}
                  </select>
                </div>
              )}
              <div className="tauze-field-group">
                <label className="tauze-label" htmlFor="animal-haras-dono">
                  Dono (vazio = a própria fazenda)
                </label>
                <input
                  id="animal-haras-dono"
                  className="tauze-input"
                  type="text"
                  maxLength={120}
                  value={formData.haras_dono}
                  onChange={(e) => setFormData({ ...formData, haras_dono: e.target.value })}
                />
              </div>
            </>
          )}
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="animal-responsavel">
              Peão responsável (opcional)
            </label>
            <input
              id="animal-responsavel"
              className="tauze-input"
              type="text"
              maxLength={120}
              value={formData.responsavel}
              onChange={(e) => setFormData({ ...formData, responsavel: e.target.value })}
            />
          </div>
          <div className="tauze-field-group">
            <label className="tauze-label" htmlFor="animal-registro">
              Registro na associação (opcional)
            </label>
            <input
              id="animal-registro"
              className="tauze-input"
              type="text"
              maxLength={60}
              value={formData.registro_associacao}
              onChange={(e) => setFormData({ ...formData, registro_associacao: e.target.value })}
            />
          </div>
        </>
      ) : (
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
      )}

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
