import React from 'react';
import { BrowserRouter, Navigate, Route, Routes } from 'react-router-dom';
import { NotFound } from './pages/NotFound';
import { PublicLayout } from './components/layout/PublicLayout';
import { Home } from './pages/Home';
import { About } from './pages/About';
import { Projects } from './pages/Projects';
import { ProjectDetail } from './pages/ProjectDetail';
import { Privacy } from './pages/Privacy';
import { Contact } from './pages/Contact';

import { ForgotPassword } from './pages/auth/ForgotPassword';
import { ResetPassword } from './pages/auth/ResetPassword';
import { Welcome } from './pages/auth/Welcome';
import { portalClienteUrl } from './data/site';

function PortalRedirect(){
  React.useEffect(()=>{window.location.replace(portalClienteUrl);},[]);
  return <main className="shell py-20 text-center"><p>Accede al Portal Cliente de MONOLITHE.</p><a className="text-brand underline" href={portalClienteUrl}>Continuar a mi cuenta</a></main>;
}

export function App() {
  return (
    <BrowserRouter>
      <Routes>
        <Route element={<PublicLayout />}>
          <Route path="/" element={<Home />} />
          <Route path="/nosotros" element={<About />} />
          <Route path="/proyectos" element={<Projects />} />
          <Route path="/proyectos/:slug" element={<ProjectDetail />} />
          <Route path="/beneficios" element={<Navigate to="/proyectos" replace />} />
          <Route path="/contacto" element={<Contact />} />
          <Route path="/privacidad" element={<Privacy />} />
        </Route>

        <Route path="/mi-cuenta" element={<PortalRedirect />} />
        <Route path="/mi-cuenta/recuperar" element={<ForgotPassword />} />
        <Route path="/mi-cuenta/nueva-contrasena" element={<ResetPassword />} />
        <Route path="/mi-cuenta/bienvenida" element={<Welcome />} />

        <Route path="*" element={<NotFound />} />
      </Routes>
    </BrowserRouter>);

}