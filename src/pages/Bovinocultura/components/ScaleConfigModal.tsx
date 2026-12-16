import React, { useRef, useEffect, useState } from 'react';
import toast from 'react-hot-toast';
import {
  Bluetooth,
  Usb,
  Wifi,
  CheckCircle2,
  AlertCircle,
  Cpu,
  RefreshCw,
  Terminal,
  Zap,
  X,
  Copy,
} from 'lucide-react';
import { SidePanel } from '../../../components/Layout/SidePanel';
import {
  useScale,
  type ScaleBrand,
  type ScaleConnectionType,
} from '../../../contexts/ScaleContext';
import {
  avisoSuporteNavegador,
  CUSTOM_EXPR_PADRAO,
  montarTextoSuporte,
  type CustomScaleExpr,
  type CustomUnit,
} from '../../../utils/scaleParsers';
import './ScaleConfigModal.css';

interface ScaleConfigModalProps {
  isOpen: boolean;
  onClose: () => void;
}

const BRANDS: ScaleBrand[] = ['TRUTEST', 'GALLAGHER', 'COIMMA', 'DIGISTAR', 'OUTRO'];

const BAUD_RATES = ['1200', '2400', '4800', '9600', '19200', '38400', '115200'];

const BT_SUPPORT = 'bluetooth' in navigator;
const SERIAL_SUPPORT = 'serial' in navigator;
const AVISO_SUPORTE = avisoSuporteNavegador({ bluetooth: BT_SUPPORT, serial: SERIAL_SUPPORT });

const BAUD_KEY = 'tauze_scale_baud';
function lerBaudSalvo(): string {
  const v = localStorage.getItem(BAUD_KEY);
  return v && BAUD_RATES.includes(v) ? v : '9600';
}

export function ScaleConfigModal({ isOpen, onClose }: ScaleConfigModalProps) {
  const {
    state,
    setBrand,
    setConnectionType,
    setCustomExpr,
    connectBluetooth,
    connectSerial,
    disconnect,
  } = useScale();
  const {
    status,
    brand,
    connectionType,
    deviceName,
    currentWeight,
    stableWeight,
    rawLog,
    diag,
    customExpr,
    errorMessage,
  } = state;

  const terminalRef = useRef<HTMLDivElement>(null);
  const [baudRate, setBaudRate] = useState<string>(lerBaudSalvo);
  const [mostrarDiag, setMostrarDiag] = useState(false);
  const [expr, setExpr] = useState<CustomScaleExpr>(customExpr ?? CUSTOM_EXPR_PADRAO);

  // Troca de aparelho: carrega a expressão guardada para ele (ajuste durante a renderização, sem efeito)
  const [exprBase, setExprBase] = useState(customExpr);
  if (exprBase !== customExpr) {
    setExprBase(customExpr);
    setExpr(customExpr ?? CUSTOM_EXPR_PADRAO);
  }

  // Auto-scroll terminal
  useEffect(() => {
    if (terminalRef.current) {
      terminalRef.current.scrollTop = terminalRef.current.scrollHeight;
    }
  }, [rawLog]);

  const isConnected = status === 'CONNECTED';
  const isConnecting = status === 'CONNECTING';
  const isDisabled = isConnected || isConnecting;

  const handleConnect = async () => {
    if (connectionType === 'BLUETOOTH') {
      await connectBluetooth();
    } else {
      await connectSerial(parseInt(baudRate, 10));
    }
  };

  const handleCopyLogs = async () => {
    try {
      await navigator.clipboard.writeText(rawLog.join('\n'));
      toast.success('Log copiado.');
    } catch {
      toast.error('Não foi possível copiar o log.');
    }
  };

  const handleCopySuporte = async () => {
    const texto = montarTextoSuporte({
      marca: brand,
      conexao: connectionType === 'BLUETOOTH' ? 'Bluetooth' : `USB/serial a ${baudRate} baud`,
      aparelho: deviceName,
      navegador: navigator.userAgent,
      expr: customExpr,
      linhas: diag,
    });
    try {
      await navigator.clipboard.writeText(texto);
      toast.success('Diagnóstico copiado. Cole na conversa com o suporte.');
    } catch {
      toast.error('Não foi possível copiar. Selecione o texto e copie manualmente.');
    }
  };

  // Tipo escolhido sem suporte no navegador (ex.: preferência salva em outro navegador)
  const tipoSemSuporte =
    (connectionType === 'BLUETOOTH' && !BT_SUPPORT) ||
    (connectionType === 'USB' && !SERIAL_SUPPORT);

  const submitLabel = isConnecting
    ? 'Conectando...'
    : isConnected
      ? 'Concluir'
      : 'Conectar Balança';

  return (
    <SidePanel
      isOpen={isOpen}
      onClose={onClose}
      title="Configuração de Balança"
      subtitle="Integração em tempo real com troncos e balanças eletrônicas"
      icon={Zap}
      submitLabel={submitLabel}
      iconSubmit={isConnected ? CheckCircle2 : Zap}
      submitDisabled={!isConnected && tipoSemSuporte}
      onSubmit={(e) => {
        // Enter dentro do form não pode recarregar a página (envio nativo)
        e?.preventDefault?.();
        if (isConnected) {
          onClose();
        } else {
          void handleConnect();
        }
      }}
      loading={isConnecting}
      size="medium"
    >
      <div style={{ display: 'flex', flexDirection: 'column', gap: 24 }}>
        {AVISO_SUPORTE && (
          <div className="scale-status-panel error" role="alert">
            <AlertCircle size={18} style={{ flexShrink: 0 }} />
            <span style={{ fontSize: 13 }}>{AVISO_SUPORTE}</span>
          </div>
        )}

        {/* ── Marca / Fabricante ──────────────────────────────── */}
        <div>
          <p
            style={{
              fontSize: 12,
              fontWeight: 700,
              color: 'hsl(var(--text-muted))',
              textTransform: 'uppercase',
              letterSpacing: '0.06em',
              marginBottom: 10,
            }}
          >
            Marca / Fabricante do Equipamento
          </p>
          <div style={{ display: 'flex', gap: 8 }}>
            {BRANDS.map((b) => (
              <button
                type="button"
                key={b}
                className={`scale-brand-btn ${brand === b ? 'active' : ''}`}
                onClick={() => setBrand(b)}
                disabled={isDisabled}
              >
                {b}
              </button>
            ))}
          </div>
        </div>

        {brand === 'OUTRO' && (
          <div
            style={{
              padding: 14,
              background: 'hsl(var(--bg-secondary))',
              borderRadius: 12,
              border: '1px solid hsl(var(--border))',
              display: 'flex',
              flexDirection: 'column',
              gap: 10,
            }}
          >
            <p style={{ fontSize: 12, fontWeight: 700, color: 'hsl(var(--text-muted))' }}>
              Como ler o peso deste aparelho
            </p>
            <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
              Veja no Diagnóstico (abaixo) o que o indicador envia e diga em qual posição da linha
              está o peso. Fica guardado neste aparelho{deviceName ? ` (${deviceName})` : ''}.
            </p>
            <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr 1fr', gap: 10 }}>
              <div className="scale-input-group">
                <label className="scale-input-label" htmlFor="scale-sep">
                  Separador
                </label>
                <input
                  id="scale-sep"
                  className="tauze-input"
                  value={expr.separador}
                  maxLength={3}
                  placeholder="vazio = linha toda"
                  onChange={(e) => setExpr({ ...expr, separador: e.target.value })}
                />
              </div>
              <div className="scale-input-group">
                <label className="scale-input-label" htmlFor="scale-pos">
                  Posição do peso
                </label>
                <input
                  id="scale-pos"
                  className="tauze-input"
                  type="number"
                  min={1}
                  max={20}
                  value={expr.posicao}
                  onChange={(e) =>
                    setExpr({ ...expr, posicao: Math.max(1, parseInt(e.target.value, 10) || 1) })
                  }
                />
              </div>
              <div className="scale-input-group">
                <label className="scale-input-label" htmlFor="scale-un">
                  Unidade
                </label>
                <select
                  id="scale-un"
                  className="tauze-input"
                  value={expr.unidade}
                  onChange={(e) => setExpr({ ...expr, unidade: e.target.value as CustomUnit })}
                >
                  <option value="KG">kg</option>
                  <option value="G">gramas</option>
                  <option value="LB">libras</option>
                </select>
              </div>
            </div>
            <button
              type="button"
              className="btn-secondary"
              style={{ alignSelf: 'flex-start' }}
              onClick={() => {
                setCustomExpr(expr);
                toast.success('Leitura guardada para este aparelho.');
              }}
            >
              Guardar
            </button>
          </div>
        )}

        {/* ── Tipo de Comunicação ─────────────────────────────── */}
        <div>
          <p
            style={{
              fontSize: 12,
              fontWeight: 700,
              color: 'hsl(var(--text-muted))',
              textTransform: 'uppercase',
              letterSpacing: '0.06em',
              marginBottom: 10,
            }}
          >
            Tipo de Comunicação
          </p>
          <div style={{ display: 'flex', gap: 12 }}>
            {/* Bluetooth */}
            <button
              type="button"
              className={`scale-conn-btn ${connectionType === 'BLUETOOTH' ? 'active' : ''}`}
              onClick={() => setConnectionType('BLUETOOTH')}
              disabled={isDisabled || !BT_SUPPORT}
              title={!BT_SUPPORT ? 'Use Chrome ou Edge no computador ou Android' : undefined}
            >
              <Bluetooth size={22} />
              BLUETOOTH
              {!BT_SUPPORT && <span className="scale-conn-soon">CHROME</span>}
            </button>

            {/* Wi-Fi — Em breve */}
            <button
              type="button"
              className="scale-conn-btn"
              disabled
              title="Integração Wi-Fi disponível em breve"
            >
              <Wifi size={22} />
              WI-FI / IP
              <span className="scale-conn-soon">EM BREVE</span>
            </button>

            {/* USB */}
            <button
              type="button"
              className={`scale-conn-btn ${connectionType === 'USB' ? 'active' : ''}`}
              onClick={() => setConnectionType('USB')}
              disabled={isDisabled || !SERIAL_SUPPORT}
              title={!SERIAL_SUPPORT ? 'Use Chrome ou Edge no computador' : undefined}
            >
              <Usb size={22} />
              USB / SERIAL
              {!SERIAL_SUPPORT && <span className="scale-conn-soon">CHROME</span>}
            </button>
          </div>
        </div>

        {/* ── Campos por tipo ─────────────────────────────────── */}
        {connectionType === 'BLUETOOTH' && !isConnected && (
          <div
            style={{
              padding: 14,
              background: 'hsl(var(--bg-secondary))',
              borderRadius: 12,
              border: '1px solid hsl(var(--border))',
            }}
          >
            <p
              style={{
                fontSize: 12,
                fontWeight: 700,
                color: 'hsl(var(--text-muted))',
                marginBottom: 6,
              }}
            >
              Dispositivo selecionado
            </p>
            {deviceName ? (
              <div style={{ display: 'flex', alignItems: 'center', gap: 10 }}>
                <CheckCircle2 size={16} color="hsl(142 76% 45%)" />
                <span style={{ fontSize: 13, fontWeight: 700, color: 'hsl(var(--text-main))' }}>
                  {deviceName}
                </span>
              </div>
            ) : (
              <div
                style={{
                  display: 'flex',
                  alignItems: 'center',
                  gap: 8,
                  color: 'hsl(var(--text-muted))',
                }}
              >
                <Bluetooth size={14} />
                <span style={{ fontSize: 13 }}>
                  Nenhum dispositivo selecionado — clique em "Conectar Balança"
                </span>
              </div>
            )}
            {brand !== 'OUTRO' && brand !== 'COIMMA' && (
              <p style={{ fontSize: 11, color: 'hsl(var(--text-muted))', marginTop: 8 }}>
                A lista do navegador mostra só aparelhos {brand}. Não apareceu o seu? Escolha a
                marca <strong>OUTRO</strong> para listar todos os dispositivos Bluetooth.
              </p>
            )}
          </div>
        )}

        {connectionType === 'USB' && !isConnected && (
          <div style={{ display: 'grid', gridTemplateColumns: '1fr 1fr', gap: 12 }}>
            <div className="scale-input-group">
              <label className="scale-input-label">Baud Rate</label>
              <select
                className="tauze-input"
                value={baudRate}
                onChange={(e) => {
                  setBaudRate(e.target.value);
                  localStorage.setItem(BAUD_KEY, e.target.value);
                }}
                disabled={isDisabled}
              >
                {BAUD_RATES.map((r) => (
                  <option key={r} value={r}>
                    {r} baud
                  </option>
                ))}
              </select>
            </div>
            <div className="scale-input-group">
              <label className="scale-input-label">Protocolo</label>
              <div
                style={{
                  padding: '8px 12px',
                  background: 'hsl(var(--bg-secondary))',
                  borderRadius: 8,
                  border: '1px solid hsl(var(--border))',
                  fontSize: 12,
                  color: 'hsl(var(--text-muted))',
                }}
              >
                8 bits, sem paridade, 1 stop (8N1 fixo)
              </div>
            </div>
          </div>
        )}

        {/* ── Painel de status ────────────────────────────────── */}
        {status === 'IDLE' && !deviceName && connectionType === 'USB' && (
          <div className="scale-status-panel">
            <Cpu size={18} style={{ flexShrink: 0 }} />
            <span>
              Escolha o baud rate da balança e clique em "Conectar Balança" para selecionar a porta
              USB.
            </span>
          </div>
        )}

        {status === 'CONNECTING' && (
          <div className="scale-status-panel connecting">
            <RefreshCw size={18} className="scale-spin" style={{ flexShrink: 0 }} />
            <span>Aguardando autorização do browser para acessar o hardware...</span>
          </div>
        )}

        {status === 'ERROR' && (
          <div className="scale-status-panel error">
            <AlertCircle size={18} style={{ flexShrink: 0 }} />
            <div>
              <div style={{ fontWeight: 700 }}>Erro de conexão</div>
              <div style={{ fontSize: 12, marginTop: 2, opacity: 0.8 }}>{errorMessage}</div>
            </div>
          </div>
        )}

        {status === 'CONNECTED' && (
          <div style={{ display: 'flex', flexDirection: 'column', gap: 12 }}>
            {/* Status badge */}
            <div className="scale-status-panel connected">
              <div className="scale-live-dot" />
              <div style={{ flex: 1 }}>
                <div style={{ fontWeight: 700 }}>Ligação Estabelecida — {deviceName}</div>
                <div style={{ fontSize: 11, opacity: 0.8, marginTop: 2 }}>
                  {brand} · {connectionType === 'BLUETOOTH' ? 'Bluetooth BLE' : 'USB Serial'}
                </div>
              </div>
              <button
                type="button"
                onClick={disconnect}
                style={{
                  padding: '4px 12px',
                  background: 'hsl(0 84% 60% / 0.15)',
                  border: '1px solid hsl(0 84% 60% / 0.4)',
                  borderRadius: 8,
                  color: 'hsl(0 84% 60%)',
                  fontSize: 11,
                  fontWeight: 700,
                  cursor: 'pointer',
                }}
              >
                <X size={12} style={{ display: 'inline', marginRight: 4 }} />
                DESCONECTAR
              </button>
            </div>

            {/* Último peso capturado */}
            {currentWeight !== null && (
              <div className="scale-weight-display">
                <Zap size={18} color="hsl(var(--brand))" />
                <span className="scale-weight-value">{currentWeight.toFixed(1)}</span>
                <span className="scale-weight-unit">kg</span>
                <span
                  style={{
                    fontSize: 11,
                    fontWeight: 700,
                    marginLeft: 'auto',
                    color:
                      stableWeight !== null && stableWeight === currentWeight
                        ? 'hsl(142 76% 45%)'
                        : 'hsl(var(--text-muted))',
                  }}
                >
                  {stableWeight !== null && stableWeight === currentWeight
                    ? '✓ Peso estável'
                    : 'Medindo… aguardando estabilizar'}
                </span>
              </div>
            )}

            {/* Terminal */}
            <div className="scale-terminal">
              <div className="scale-terminal-header">
                <div style={{ display: 'flex', alignItems: 'center', gap: 8 }}>
                  <Terminal size={14} color="hsl(120 50% 55%)" />
                  <span style={{ fontSize: 11, fontWeight: 700, color: 'hsl(120 50% 55%)' }}>
                    Raw Data Console
                  </span>
                  <span className="scale-live-badge">LIVE</span>
                </div>
                <div style={{ display: 'flex', gap: 6 }}>
                  <button
                    type="button"
                    onClick={handleCopyLogs}
                    style={{
                      background: 'none',
                      border: 'none',
                      cursor: 'pointer',
                      color: 'hsl(120 30% 40%)',
                    }}
                    title="Copiar logs"
                  >
                    <Copy size={13} />
                  </button>
                </div>
              </div>
              <div className="scale-terminal-body" ref={terminalRef}>
                {rawLog.length === 0 && (
                  <span style={{ opacity: 0.4 }}>Aguardando dados da balança...</span>
                )}
                {rawLog.map((line, i) => (
                  <div
                    key={i}
                    className={
                      line.includes('PESO')
                        ? 'scale-log-weight'
                        : line.includes('ERRO')
                          ? 'scale-log-error'
                          : ''
                    }
                  >
                    {line}
                  </div>
                ))}
              </div>
            </div>
          </div>
        )}

        {/* ── Diagnóstico ─────────────────────────────────────── */}
        <div>
          <button
            type="button"
            className="btn-secondary"
            onClick={() => setMostrarDiag((v) => !v)}
            aria-expanded={mostrarDiag}
          >
            <Terminal size={14} /> {mostrarDiag ? 'Esconder diagnóstico' : 'Diagnóstico da balança'}
          </button>
          {mostrarDiag && (
            <div style={{ marginTop: 10, display: 'flex', flexDirection: 'column', gap: 8 }}>
              <p style={{ fontSize: 12, color: 'hsl(var(--text-muted))' }}>
                Últimas {diag.length} de até 20 linhas recebidas do indicador, como chegaram, e o
                peso que o sistema entendeu. Se aparecer "não entendido", copie e envie ao suporte.
              </p>
              <div className="scale-terminal-body" style={{ maxHeight: 220, overflowY: 'auto' }}>
                {diag.length === 0 && (
                  <span style={{ opacity: 0.6 }}>
                    Nada recebido ainda. Conecte a balança e pese algo.
                  </span>
                )}
                {diag.map((l, i) => (
                  <div key={i} className={l.peso === null ? 'scale-log-error' : 'scale-log-weight'}>
                    {l.hora} | {l.crua} | {l.peso === null ? 'não entendido' : `${l.peso} kg`}
                  </div>
                ))}
              </div>
              <button
                type="button"
                className="btn-secondary"
                style={{ alignSelf: 'flex-start' }}
                onClick={handleCopySuporte}
              >
                <Copy size={14} /> Copiar para o suporte
              </button>
            </div>
          )}
        </div>

        {/* ── Nota de compatibilidade ─────────────────────────── */}
        <div
          style={{
            fontSize: 11,
            color: 'hsl(var(--text-muted))',
            display: 'flex',
            alignItems: 'flex-start',
            gap: 6,
            padding: '8px 12px',
            background: 'hsl(var(--bg-secondary))',
            borderRadius: 8,
          }}
        >
          <AlertCircle size={13} style={{ flexShrink: 0, marginTop: 1 }} />
          <span>
            {!BT_SUPPORT || !SERIAL_SUPPORT ? (
              <>
                Este navegador não oferece{' '}
                {!BT_SUPPORT && !SERIAL_SUPPORT
                  ? 'Bluetooth nem Serial'
                  : !BT_SUPPORT
                    ? 'Bluetooth'
                    : 'Serial'}
                . Use <strong>Chrome</strong> ou <strong>Edge</strong> no desktop, em endereço
                seguro (https). Firefox e Safari/iOS não suportam.
              </>
            ) : (
              <>
                Conexão feita pelo navegador (Chrome/Edge), sem instalar nada. O peso só é lançado
                na pesagem quando estabiliza.
              </>
            )}
            {connectionType === 'USB' &&
              ' Para USB, o driver USB-Serial da balança precisa estar instalado no computador.'}
          </span>
        </div>
      </div>
    </SidePanel>
  );
}
