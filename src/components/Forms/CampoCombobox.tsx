import React, { useCallback, useEffect, useId, useLayoutEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Check, ChevronDown, Loader2 } from 'lucide-react';
import { MOBILE_SHELL_QUERY, useMediaQuery } from '../../hooks/useMediaQuery';
import { useMarcarAlterado } from '../Layout/painelContexto';

export interface Option {
  value: string;
  label: string;
}

interface CampoComboboxProps {
  value: string;
  opcoes: Option[];
  /** Texto do campo: o rótulo escolhido quando fechado, a busca quando aberto. */
  texto: string;
  onTexto: (texto: string) => void;
  aberto: boolean;
  onAbrir: () => void;
  onFechar: () => void;
  onEscolher: (opcao: Option) => void;
  /** Presente quando o texto digitado pode virar um item novo. */
  onCriar?: () => void;
  onFoco?: () => void;
  /** `foiParaOutroCampo`: o foco passou para outro campo ou botão da tela (Tab ou clique), não para a lista. */
  onSair?: (foiParaOutroCampo: boolean) => void;
  /** Busca no servidor em andamento: a lista ainda é a da busca anterior. */
  carregando?: boolean;
  placeholder: string;
  icon?: React.ReactNode;
  disabled?: boolean;
  height?: string;
  ariaLabel?: string;
}

const ALTURA_LISTA = 250;

/** O campo ainda aparece na tela e dentro de todas as áreas roláveis que o contêm? */
const campoVisivel = (el: HTMLElement): boolean => {
  const r = el.getBoundingClientRect();
  let topo = 0;
  let base = window.innerHeight;
  for (let pai = el.parentElement; pai; pai = pai.parentElement) {
    if (/(auto|scroll|hidden)/.test(getComputedStyle(pai).overflowY) && pai !== document.body) {
      const p = pai.getBoundingClientRect();
      topo = Math.max(topo, p.top);
      base = Math.min(base, p.bottom);
    }
  }
  return r.bottom > topo && r.top < base;
};

const LINHAS_POR_VEZ = 100;

/** Parte visual e de teclado comum a `SearchableSelect` e `AsyncSearchableSelect`. */
export const CampoCombobox: React.FC<CampoComboboxProps> = ({
  value,
  opcoes,
  texto,
  onTexto,
  aberto,
  onAbrir,
  onFechar,
  onEscolher,
  onCriar,
  onFoco,
  onSair,
  carregando = false,
  placeholder,
  icon,
  disabled = false,
  height,
  ariaLabel,
}) => {
  const idLista = useId();
  const campoRef = useRef<HTMLDivElement>(null);
  const inputRef = useRef<HTMLInputElement>(null);
  const listaRef = useRef<HTMLDivElement>(null);
  const celular = useMediaQuery(MOBILE_SHELL_QUERY);
  const marcarAlterado = useMarcarAlterado();
  const [posicao, setPosicao] = useState<React.CSSProperties>({});

  // "+ Criar", quando existe, é a última linha: antes vem o que já está cadastrado, para o Enter não
  // criar "mombaça" ao lado de "Mombaça (Panicum maximum)".
  const posCriar = opcoes.length;
  const total = opcoes.length + (onCriar ? 1 : 0);
  const andouRef = useRef(false);
  // Cadastro com milhares de nomes: desenha 100 por vez (a busca olha todos) e cresce com as setas ou a rolagem.
  const [mostradas, setMostradas] = useState(LINHAS_POR_VEZ);
  const [ativoBruto, setAtivo] = useState(-1);
  // Enquanto a busca no servidor não volta, a lista é a anterior: Enter escolheria o item errado.
  const ativo = aberto && !carregando && ativoBruto < total ? ativoBruto : -1;

  const reposicionar = useCallback(() => {
    const el = campoRef.current;
    if (!el) {
      return;
    }
    const r = el.getBoundingClientRect();
    const abaixo = window.innerHeight - r.bottom;
    const largura = Math.max(r.width, Math.min(220, window.innerWidth - 16));
    const paraCima = abaixo < ALTURA_LISTA && r.top > abaixo;
    setPosicao({
      left: Math.max(8, Math.min(r.left, window.innerWidth - largura - 8)),
      width: largura,
      maxHeight: ALTURA_LISTA,
      ...(paraCima ? { bottom: window.innerHeight - r.top + 4 } : { top: r.bottom + 4 }),
    });
  }, []);

  useLayoutEffect(() => {
    if (aberto && !celular) {
      reposicionar();
    }
  }, [aberto, celular, reposicionar]);

  useEffect(() => {
    if (!aberto) {
      return;
    }
    const aoClicar = (e: MouseEvent) => {
      const alvo = e.target as Node;
      if (!campoRef.current?.contains(alvo) && !listaRef.current?.contains(alvo)) {
        onFechar();
      }
    };
    // Rolar a tela leva a lista junto; só fecha quando o campo some.
    const aoRolar = (e: Event) => {
      if (celular || (e.target instanceof Node && listaRef.current?.contains(e.target))) {
        return;
      }
      if (campoRef.current && !campoVisivel(campoRef.current)) {
        onFechar();
      } else {
        reposicionar();
      }
    };
    document.addEventListener('mousedown', aoClicar);
    window.addEventListener('scroll', aoRolar, true);
    window.addEventListener('resize', aoRolar);
    return () => {
      document.removeEventListener('mousedown', aoClicar);
      window.removeEventListener('scroll', aoRolar, true);
      window.removeEventListener('resize', aoRolar);
    };
  }, [aberto, celular, onFechar, reposicionar]);

  useEffect(() => {
    if (ativo >= 0) {
      document.getElementById(`${idLista}-${ativo}`)?.scrollIntoView?.({ block: 'nearest' });
    }
  }, [ativo, idLista]);

  const abrir = () => {
    if (!disabled && !aberto) {
      setAtivo(-1);
      setMostradas(
        Math.max(LINHAS_POR_VEZ, opcoes.findIndex((o) => o.value === value) + LINHAS_POR_VEZ / 2)
      );
      onAbrir();
    }
  };

  const escolher = (i: number) => {
    marcarAlterado();
    if (onCriar && i === posCriar) {
      onCriar();
    } else {
      onEscolher(opcoes[i]);
    }
    onFechar();
  };

  const aoSair = (e: React.FocusEvent) => {
    const destino = e.relatedTarget as Node | null;
    onSair?.(!!destino && !listaRef.current?.contains(destino));
  };

  const aoTeclar = (e: React.KeyboardEvent<HTMLInputElement>) => {
    if (e.key === 'ArrowDown' || e.key === 'ArrowUp') {
      e.preventDefault();
      andouRef.current = true;
      if (!aberto) {
        abrir();
        setAtivo(
          Math.max(
            0,
            opcoes.findIndex((o) => o.value === value)
          )
        );
      } else if (total > 0) {
        const passo = e.key === 'ArrowDown' ? 1 : -1;
        const novo = ativo < 0 ? (passo > 0 ? 0 : total - 1) : (ativo + passo + total) % total;
        setMostradas((n) => (novo >= n ? novo + LINHAS_POR_VEZ : n));
        setAtivo(novo);
      }
    } else if (e.key === 'Enter' && aberto) {
      // Com a lista aberta, Enter escolhe; nunca envia o formulário.
      e.preventDefault();
      if (ativo >= 0) {
        escolher(ativo);
        inputRef.current?.focus();
        requestAnimationFrame(() => inputRef.current?.select());
      }
    } else if (e.key === 'Escape' && aberto) {
      // Só a lista: o painel de trás continua aberto.
      e.preventDefault();
      e.stopPropagation();
      onFechar();
    } else if (e.key === 'Tab' && aberto) {
      // Em campo de texto livre, sair confirma o que foi digitado (onSair), não o primeiro parecido.
      if (ativo >= 0 && (!onCriar || andouRef.current)) {
        escolher(ativo);
      } else {
        onFechar();
      }
    }
  };

  const aoDigitar = (e: React.ChangeEvent<HTMLInputElement>) => {
    if (!aberto) {
      onAbrir();
    }
    andouRef.current = false;
    onTexto(e.target.value);
    setMostradas(LINHAS_POR_VEZ);
    setAtivo(e.target.value.trim() ? 0 : -1);
  };

  const aria = {
    role: 'combobox',
    'aria-expanded': aberto,
    'aria-controls': aberto ? idLista : undefined,
    'aria-haspopup': 'listbox' as const,
    'aria-autocomplete': 'list' as const,
    'aria-activedescendant': ativo >= 0 ? `${idLista}-${ativo}` : undefined,
    autoComplete: 'off',
  };

  const linha = (i: number, escolhida: boolean): React.CSSProperties => ({
    padding: celular ? '14px 12px' : '8px 12px',
    cursor: 'pointer',
    borderRadius: '4px',
    display: 'flex',
    alignItems: 'center',
    justifyContent: 'space-between',
    background:
      ativo === i
        ? 'hsl(var(--brand) / 0.16)'
        : escolhida
          ? 'hsl(var(--brand) / 0.08)'
          : 'transparent',
  });

  const itens = (
    <div
      id={idLista}
      role="listbox"
      aria-label={ariaLabel ?? placeholder}
      style={{ overflowY: 'auto', padding: '4px' }}
      onScroll={(e) => {
        const l = e.currentTarget;
        if (mostradas < opcoes.length && l.scrollHeight - l.scrollTop - l.clientHeight < 200) {
          setMostradas((n) => n + LINHAS_POR_VEZ);
        }
      }}
    >
      {opcoes.length === 0 && !onCriar && !carregando ? (
        <div
          style={{
            padding: '16px',
            textAlign: 'center',
            color: 'hsl(var(--text-muted))',
            fontSize: '13px',
          }}
        >
          Nenhum resultado encontrado.
        </div>
      ) : (
        opcoes.slice(0, mostradas).map((opt, i) => {
          const escolhida = value === opt.value;
          return (
            <div
              key={opt.value}
              id={`${idLista}-${i}`}
              role="option"
              aria-selected={escolhida}
              onMouseMove={() => setAtivo(i)}
              onClick={(e) => {
                e.stopPropagation();
                escolher(i);
                inputRef.current?.blur();
              }}
              style={linha(i, escolhida)}
            >
              <span
                style={{
                  fontSize: celular ? '15px' : '13px',
                  fontWeight: escolhida ? 700 : 500,
                  color: escolhida ? 'hsl(var(--brand))' : 'hsl(var(--text-main))',
                }}
              >
                {opt.label}
              </span>
              {escolhida && <Check size={16} color="hsl(var(--brand))" />}
            </div>
          );
        })
      )}
      {onCriar && (
        <div
          id={`${idLista}-${posCriar}`}
          role="option"
          aria-selected={false}
          onMouseMove={() => setAtivo(posCriar)}
          onClick={(e) => {
            e.stopPropagation();
            escolher(posCriar);
            inputRef.current?.blur();
          }}
          style={{
            ...linha(posCriar, true),
            color: 'hsl(var(--brand))',
            fontWeight: 600,
            marginTop: '4px',
          }}
        >
          + Criar "{texto}"
        </div>
      )}
    </div>
  );

  return (
    <div ref={campoRef} style={{ position: 'relative', width: '100%' }}>
      <div
        className={`tauze-input ${aberto ? 'focused' : ''} ${disabled ? 'disabled' : ''}`}
        style={{
          display: 'flex',
          alignItems: 'center',
          justifyContent: 'space-between',
          padding: '0 14px',
          background: disabled ? 'hsl(var(--bg-main) / 0.5)' : 'var(--bg-main)',
          minHeight: height || '48px',
          height: height || 'auto',
          cursor: disabled ? 'not-allowed' : 'text',
          opacity: disabled ? 0.6 : 1,
          border: aberto ? '1px solid hsl(var(--brand))' : undefined,
          boxShadow: aberto ? '0 0 0 4px hsl(var(--brand) / 0.1)' : undefined,
        }}
        onClick={() => {
          if (!disabled) {
            abrir();
            inputRef.current?.focus();
          }
        }}
      >
        <div
          style={{
            display: 'flex',
            alignItems: 'center',
            flexWrap: 'nowrap',
            gap: '8px',
            overflow: 'hidden',
            flex: 1,
            minWidth: 0,
            height: '100%',
          }}
        >
          {icon && <span style={{ color: '#94a3b8', display: 'flex' }}>{icon}</span>}
          <input
            {...aria}
            ref={inputRef}
            type="text"
            aria-label={ariaLabel}
            value={celular && aberto ? '' : texto}
            placeholder={placeholder}
            // No celular a busca é feita na folha: o teclado não abre por cima da lista.
            readOnly={celular}
            onChange={aoDigitar}
            onKeyDown={aoTeclar}
            onFocus={() => {
              onFoco?.();
              abrir();
            }}
            onBlur={aoSair}
            disabled={disabled}
            style={{
              border: 'none',
              background: 'transparent',
              outline: 'none',
              width: '100%',
              minWidth: 0,
              padding: height ? '0' : '10px 0',
              height: height ? '100%' : 'auto',
              fontSize: '13px',
              color: 'inherit',
              cursor: disabled ? 'not-allowed' : 'inherit',
              textOverflow: 'ellipsis',
            }}
          />
        </div>
        <div
          style={{ cursor: 'pointer', padding: '4px' }}
          onClick={(e) => {
            e.stopPropagation();
            if (aberto) {
              onFechar();
            } else {
              abrir();
            }
          }}
        >
          {carregando ? (
            <Loader2 size={16} color="#94a3b8" className="animate-spin" />
          ) : (
            <ChevronDown
              size={16}
              color="#94a3b8"
              style={{
                transform: aberto ? 'rotate(180deg)' : 'none',
                transition: 'transform 0.2s',
              }}
            />
          )}
        </div>
      </div>

      {aberto &&
        createPortal(
          celular ? (
            <div
              onClick={(e) => {
                e.stopPropagation();
                if (e.target === e.currentTarget) {
                  onFechar();
                }
              }}
              style={{
                position: 'fixed',
                inset: 0,
                zIndex: 99999,
                background: 'rgba(5, 8, 15, 0.6)',
                display: 'flex',
                alignItems: 'flex-end',
              }}
            >
              <div
                ref={listaRef}
                style={{
                  width: '100%',
                  height: '70dvh',
                  display: 'flex',
                  flexDirection: 'column',
                  background: 'hsl(var(--bg-card))',
                  borderRadius: '16px 16px 0 0',
                  paddingBottom: 'env(safe-area-inset-bottom)',
                }}
              >
                <div style={{ display: 'flex', gap: '8px', padding: '12px' }}>
                  <input
                    {...aria}
                    type="text"
                    className="tauze-input"
                    aria-label="Buscar na lista"
                    placeholder="Buscar"
                    enterKeyHint="done"
                    value={texto}
                    onChange={aoDigitar}
                    onKeyDown={aoTeclar}
                    onFocus={onFoco}
                    onBlur={aoSair}
                    style={{ flex: 1, fontSize: '16px' }}
                  />
                  <button type="button" className="glass-btn secondary" onClick={onFechar}>
                    Fechar
                  </button>
                </div>
                {itens}
              </div>
            </div>
          ) : (
            <div
              ref={listaRef}
              // Clicar na barra de rolagem não pode tirar o foco do campo e confirmar o texto.
              onMouseDown={(e) => e.preventDefault()}
              style={{
                position: 'fixed',
                zIndex: 99999,
                background: 'hsl(var(--bg-card))',
                border: '1px solid hsl(var(--border))',
                borderRadius: '12px',
                boxShadow: '0 10px 30px -10px rgb(0 0 0 / 0.5)',
                display: 'flex',
                flexDirection: 'column',
                overflow: 'hidden',
                ...posicao,
              }}
            >
              {itens}
            </div>
          ),
          document.body
        )}
    </div>
  );
};
