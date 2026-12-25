import { Skeleton } from './Skeleton';

/**
 * Lugar dos cartões enquanto a lista carrega: mesma grade, mesma medida e mesmo desenho do cartão real, para a
 * tela não mudar de formato quando a resposta chega. Sem ele, a tela afirmava "Nenhum … cadastrado" até lá.
 * Com `altura`, vira um bloco simples para quadros que não são cartão de lista.
 */
export function CartoesCarregando({
  altura,
  quantos = altura ? 3 : 6,
}: Readonly<{ quantos?: number; altura?: number }>) {
  return (
    <>
      {Array.from({ length: quantos }, (_, i) => (
        <div
          key={i}
          className={altura ? undefined : 'cartao-lista carregando'}
          role={i === 0 ? 'status' : undefined}
          aria-label={i === 0 ? 'Carregando a lista' : undefined}
          aria-hidden={i === 0 ? undefined : true}
        >
          {altura ? (
            <Skeleton height={altura} style={{ borderRadius: '16px' }} />
          ) : (
            <>
              <div className="card-left-section">
                <Skeleton width={56} height={56} style={{ borderRadius: '18px' }} />
                <div className="card-bottom-actions">
                  {[0, 1, 2].map((b) => (
                    <Skeleton key={b} width={32} height={32} style={{ borderRadius: '10px' }} />
                  ))}
                </div>
              </div>
              <div className="card-main-content">
                <Skeleton width="65%" height={18} />
                <Skeleton width="40%" height={16} />
                <Skeleton width="100%" height={32} />
                <Skeleton width="80%" height={14} />
              </div>
            </>
          )}
        </div>
      ))}
    </>
  );
}
