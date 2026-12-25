/** Escolhe o que carregar: a página do site para o visitante, o sistema para o resto. */
import { abertoPeloIcone, abreInicio, temSessaoGuardada, voltaDoLogin } from './lib/visitante';

if (window.location.pathname === '/' && !temSessaoGuardada()) {
  const volta = voltaDoLogin();
  if (volta === 'recusado') {
    window.history.replaceState(null, '', '/login?entrada=recusada');
  } else if (!volta && abertoPeloIcone()) {
    // quem abre pelo ícone do celular já é cliente: vai para o login, não para a página de vendas
    window.history.replaceState(null, '', '/login');
  }
  if (volta || abertoPeloIcone()) {
    document.getElementById('root')!.innerHTML = '';
  }
}

if (abreInicio(window.location.pathname)) {
  void import('./visitante');
} else {
  void import('./aplicativo');
}
