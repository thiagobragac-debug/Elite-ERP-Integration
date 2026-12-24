import React, { useCallback, useEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { Barcode, Camera, X } from 'lucide-react';
import {
  FORMATOS_ESTOQUE,
  construtorDetector,
  normalizarCodigo,
  suportaLeituraPorCamera,
} from '../../lib/leitorCodigo';

interface LeitorCodigoBarrasProps {
  /** Recebe o código lido (câmera, leitor USB ou digitação), já normalizado. */
  onCodigo: (codigo: string) => void;
  /** Texto do botão. */
  label?: string;
  /** Mantém a janela aberta depois de cada leitura (contagem de inventário). */
  continuo?: boolean;
  /** Mensagem mostrada na janela depois de cada leitura (ex.: "Sal mineral: 2 cx"). */
  ultimoResultado?: string | null;
  disabled?: boolean;
  title?: string;
}

const INTERVALO_LEITURA_MS = 250;
const REPETICAO_MS = 2000;

/**
 * Leitor de código de barras único do estoque: câmera (BarcodeDetector do navegador) com campo de
 * digitação que também serve de leitor USB (o leitor digita o código e envia Enter).
 */
export const LeitorCodigoBarras: React.FC<LeitorCodigoBarrasProps> = ({
  onCodigo,
  label = 'Ler código',
  continuo = false,
  ultimoResultado = null,
  disabled = false,
  title = 'Ler código de barras pela câmera, leitor USB ou digitação',
}) => {
  const [aberto, setAberto] = useState(false);
  const [digitado, setDigitado] = useState('');
  const [erroCamera, setErroCamera] = useState<string | null>(null);
  const [cameraLigada, setCameraLigada] = useState(false);
  const videoRef = useRef<HTMLVideoElement | null>(null);
  const streamRef = useRef<MediaStream | null>(null);
  const timerRef = useRef<number | null>(null);
  const ultimoRef = useRef<{ codigo: string; em: number }>({ codigo: '', em: 0 });
  const onCodigoRef = useRef(onCodigo);
  const camera = suportaLeituraPorCamera();

  useEffect(() => {
    onCodigoRef.current = onCodigo;
  }, [onCodigo]);

  const pararCamera = useCallback(() => {
    if (timerRef.current !== null) {
      window.clearInterval(timerRef.current);
      timerRef.current = null;
    }
    streamRef.current?.getTracks().forEach((t) => t.stop());
    streamRef.current = null;
    setCameraLigada(false);
  }, []);

  const fechar = useCallback(() => {
    pararCamera();
    setAberto(false);
    setDigitado('');
    setErroCamera(null);
  }, [pararCamera]);

  const entregar = useCallback(
    (bruto: string) => {
      const codigo = normalizarCodigo(bruto);
      if (!codigo) {
        return;
      }
      const agora = Date.now();
      // A câmera vê o mesmo código várias vezes por segundo; conta uma leitura só.
      if (ultimoRef.current.codigo === codigo && agora - ultimoRef.current.em < REPETICAO_MS) {
        return;
      }
      ultimoRef.current = { codigo, em: agora };
      onCodigoRef.current(codigo);
      if (!continuo) {
        fechar();
      }
    },
    [continuo, fechar]
  );

  const ligarCamera = useCallback(async () => {
    setErroCamera(null);
    const Detector = construtorDetector();
    if (!Detector || !navigator.mediaDevices?.getUserMedia) {
      return;
    }
    try {
      const stream = await navigator.mediaDevices.getUserMedia({
        video: { facingMode: { ideal: 'environment' } },
        audio: false,
      });
      streamRef.current = stream;
      const video = videoRef.current;
      if (!video) {
        stream.getTracks().forEach((t) => t.stop());
        return;
      }
      video.srcObject = stream;
      await video.play();
      setCameraLigada(true);
      const detector = new Detector({ formats: FORMATOS_ESTOQUE });
      timerRef.current = window.setInterval(async () => {
        if (!videoRef.current || videoRef.current.readyState < 2) {
          return;
        }
        try {
          const achados = await detector.detect(videoRef.current);
          if (achados.length > 0) {
            entregar(achados[0].rawValue);
          }
        } catch {
          // Quadro sem código: segue tentando.
        }
      }, INTERVALO_LEITURA_MS);
    } catch (e) {
      const negada = e instanceof DOMException && e.name === 'NotAllowedError';
      setErroCamera(
        negada
          ? 'Permissão da câmera negada. Libere a câmera no navegador ou digite o código.'
          : 'Não foi possível abrir a câmera. Digite o código ou use o leitor USB.'
      );
    }
  }, [entregar]);

  useEffect(() => {
    if (aberto && camera) {
      queueMicrotask(() => {
        void ligarCamera();
      });
    }
    return pararCamera;
  }, [aberto, camera, ligarCamera, pararCamera]);

  useEffect(() => {
    if (!aberto) {
      return;
    }
    // Fase de captura + stopPropagation: o leitor abre por cima de painéis laterais
    // (contagem, saída, nota) que também fecham no Escape. Sem isso o Escape do leitor
    // fechava o painel inteiro e perdia o que já tinha sido contado.
    const aoTeclar = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        fechar();
      }
    };
    window.addEventListener('keydown', aoTeclar, true);
    return () => window.removeEventListener('keydown', aoTeclar, true);
  }, [aberto, fechar]);

  const enviarDigitado = (e: React.FormEvent) => {
    e.preventDefault();
    e.stopPropagation();
    if (!normalizarCodigo(digitado)) {
      return;
    }
    // Digitação manual não passa pelo filtro de repetição: quem digita duas vezes quer duas.
    ultimoRef.current = { codigo: '', em: 0 };
    entregar(digitado);
    setDigitado('');
  };

  return (
    <>
      <button
        type="button"
        className="glass-btn secondary"
        onClick={() => setAberto(true)}
        disabled={disabled}
        title={title}
        aria-label={label}
        style={{ display: 'inline-flex', alignItems: 'center', gap: '6px' }}
      >
        <Barcode size={14} />
        {label}
      </button>

      {aberto &&
        createPortal(
          <div
            role="dialog"
            aria-modal="true"
            aria-label="Leitor de código de barras"
            style={{
              position: 'fixed',
              inset: 0,
              background: 'rgba(0,0,0,0.55)',
              zIndex: 10000,
              display: 'flex',
              alignItems: 'center',
              justifyContent: 'center',
              padding: '16px',
            }}
            onMouseDown={(e) => {
              if (e.target === e.currentTarget) {
                fechar();
              }
            }}
          >
            <div
              style={{
                background: 'hsl(var(--bg-card, 0 0% 100%))',
                color: 'hsl(var(--text-main, 0 0% 10%))',
                borderRadius: '16px',
                width: 'min(440px, 100%)',
                padding: '20px',
                display: 'flex',
                flexDirection: 'column',
                gap: '14px',
                boxShadow: '0 20px 60px rgba(0,0,0,0.35)',
              }}
            >
              <div style={{ display: 'flex', alignItems: 'center', gap: '8px' }}>
                <Camera size={18} />
                <strong style={{ flex: 1 }}>Ler código de barras</strong>
                <button
                  type="button"
                  onClick={fechar}
                  aria-label="Fechar leitor"
                  style={{
                    background: 'none',
                    border: 'none',
                    cursor: 'pointer',
                    color: 'inherit',
                  }}
                >
                  <X size={18} />
                </button>
              </div>

              {camera ? (
                <div
                  style={{
                    position: 'relative',
                    background: '#000',
                    borderRadius: '12px',
                    overflow: 'hidden',
                    aspectRatio: '4 / 3',
                  }}
                >
                  <video
                    ref={videoRef}
                    playsInline
                    muted
                    style={{ width: '100%', height: '100%', objectFit: 'cover' }}
                  />
                  {!cameraLigada && !erroCamera && (
                    <span
                      style={{
                        position: 'absolute',
                        inset: 0,
                        display: 'flex',
                        alignItems: 'center',
                        justifyContent: 'center',
                        color: '#fff',
                        fontSize: '13px',
                      }}
                    >
                      Abrindo a câmera...
                    </span>
                  )}
                </div>
              ) : (
                <p style={{ fontSize: '13px', margin: 0, color: 'hsl(var(--text-muted))' }}>
                  Este navegador não lê código pela câmera (Safari do iPhone e Firefox não têm o
                  recurso). Use o leitor USB ou digite o código abaixo.
                </p>
              )}

              {erroCamera && (
                <p
                  role="alert"
                  style={{ fontSize: '13px', margin: 0, color: 'hsl(var(--danger, 0 70% 45%))' }}
                >
                  {erroCamera}
                </p>
              )}

              <form onSubmit={enviarDigitado} style={{ display: 'flex', gap: '8px' }}>
                <input
                  autoFocus
                  value={digitado}
                  onChange={(e) => setDigitado(e.target.value)}
                  inputMode="numeric"
                  placeholder="Digite ou bipe o código e tecle Enter"
                  aria-label="Código de barras"
                  style={{
                    flex: 1,
                    padding: '10px 12px',
                    borderRadius: '10px',
                    border: '1px solid hsl(var(--border, 0 0% 80%))',
                    background: 'transparent',
                    color: 'inherit',
                  }}
                />
                <button
                  type="submit"
                  className="primary-btn"
                  disabled={!normalizarCodigo(digitado)}
                >
                  Buscar
                </button>
              </form>

              {continuo && (
                <p
                  aria-live="polite"
                  style={{ fontSize: '13px', margin: 0, color: 'hsl(var(--text-muted))' }}
                >
                  {ultimoResultado ?? 'A janela fica aberta: leia um item atrás do outro.'}
                </p>
              )}
            </div>
          </div>,
          document.body
        )}
    </>
  );
};
