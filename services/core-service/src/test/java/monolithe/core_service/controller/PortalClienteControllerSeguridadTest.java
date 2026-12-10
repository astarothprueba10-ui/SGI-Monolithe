package monolithe.core_service.controller;

import java.lang.reflect.Method;
import java.util.List;
import java.util.UUID;

import monolithe.core_service.config.SecurityConfig;
import monolithe.core_service.service.CrmSeparacionStorageService;
import monolithe.core_service.service.PortalClienteService;
import monolithe.core_service.service.PortalDocumentoStorageService;
import org.junit.jupiter.api.Test;
import org.springframework.http.HttpStatus;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.server.ResponseStatusException;
import tools.jackson.databind.json.JsonMapper;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

/**
 * Contrato de transporte 5.4.6.
 * Los filtros Spring validan firma JWT en runtime; esta clase prueba extracción,
 * mapeo de autoridad, anotaciones restrictivas y cabeceras no-store.
 */
class PortalClienteControllerSeguridadTest {
    private static Jwt jwt(String sub, List<String> roles) {
        return Jwt.withTokenValue("jwt-sintetico")
                .header("alg","HS256")
                .subject(sub)
                .claim("authorities",roles)
                .build();
    }

    private static PortalClienteController controller(PortalClienteService service,
            CrmSeparacionStorageService storage,
            PortalDocumentoStorageService documents) {
        return new PortalClienteController(service,storage,documents);
    }

    @Test
    void autoridadesJwtSeMapeanSinCambiarPrefijo() {
        var converter = new SecurityConfig().jwtAuthenticationConverter();
        var convertido = converter.convert(jwt("9",List.of("ROLE_CLIENTE")));
        assertNotNull(convertido);
        assertTrue(convertido.getAuthorities().stream().anyMatch(a ->
                a.getAuthority().equals("ROLE_CLIENTE")));
        var empleado = converter.convert(jwt("5",List.of("ROLE_ASESOR")));
        assertNotNull(empleado);
        assertFalse(empleado.getAuthorities().stream().anyMatch(a ->
                a.getAuthority().equals("ROLE_CLIENTE")));
    }

    @Test
    void todaRutaDelPortalExigeRolCliente() {
        int rutas = 0;
        for (Method method : PortalClienteController.class.getDeclaredMethods()) {
            if (method.isAnnotationPresent(GetMapping.class)
                    || method.isAnnotationPresent(PostMapping.class)) {
                rutas++;
                PreAuthorize annotation = method.getAnnotation(PreAuthorize.class);
                assertNotNull(annotation,"Ruta sin @PreAuthorize: "+method.getName());
                assertEquals("hasAuthority('ROLE_CLIENTE')", annotation.value(),
                        "Ruta con permiso distinto: "+method.getName());
            }
        }
        assertEquals(19,rutas,"El contrato de rutas cambió; revisar seguridad.");
    }

    @Test
    void liquidacionesAnulacionSoloUsanActorJwtYNoSeCachean() {
        var service=mock(PortalClienteService.class);
        var c=controller(service,mock(CrmSeparacionStorageService.class),mock(PortalDocumentoStorageService.class));
        var payload=new JsonMapper().readTree("{\"items\":[]}");
        when(service.liquidacionesAnulacionPrivadas(9L)).thenReturn(payload);
        var r=c.liquidacionesAnulacion(jwt("9",List.of("ROLE_CLIENTE")));
        assertEquals("no-store",r.getHeaders().getCacheControl());
        assertEquals(payload,r.getBody());
        assertEquals(HttpStatus.UNAUTHORIZED,assertThrows(ResponseStatusException.class,
                ()->c.liquidacionesAnulacion(jwt("0",List.of("ROLE_CLIENTE")))).getStatusCode());
        verify(service).liquidacionesAnulacionPrivadas(9L);
        verifyNoMoreInteractions(service);
    }

    @Test
    void asesorYSoporteUsanIdentidadJwtYRestringenGestion() {
        var service=mock(PortalClienteService.class);
        var c=controller(service,mock(CrmSeparacionStorageService.class),mock(PortalDocumentoStorageService.class));
        var buyer=jwt("9",List.of("ROLE_CLIENTE"));
        var peticion=UUID.fromString("97d3ed23-ad56-4b57-a667-8781bf5fd7f9");
        var req=new PortalClienteController.TicketRequest(30L,peticion,"ERROR","Fallo de prueba","Descripción de prueba del fallo técnico.",null);
        assertEquals("no-store",c.asesores(buyer).getHeaders().getCacheControl());
        assertEquals("no-store",c.soporte(buyer).getHeaders().getCacheControl());
        assertEquals("no-store",c.crearTicket(buyer,req).getHeaders().getCacheControl());
        verify(service).asesoresPrivados(9L);
        verify(service).soportePrivado(9L);
        verify(service).crearTicket(9L,30L,peticion,"ERROR","Fallo de prueba","Descripción de prueba del fallo técnico.",null);
        assertEquals("no-store",c.evidenciaSoporte(buyer,1L).getHeaders().getCacheControl());
        verify(service).evidenciaCliente(9L,1L);
        assertEquals(HttpStatus.UNAUTHORIZED,assertThrows(ResponseStatusException.class,
                ()->c.crearTicket(jwt("0",List.of("ROLE_CLIENTE")),req)).getStatusCode());
        assertEquals("hasAnyAuthority('ROLE_ADMINISTRADOR','ROLE_GERENCIA')",
                GestionSoporteController.class.getAnnotation(PreAuthorize.class).value());
        var admin=new GestionSoporteController(service);
        var gestor=jwt("3",List.of("ROLE_ADMINISTRADOR"));
        assertEquals("no-store",admin.tickets(gestor).getHeaders().getCacheControl());
        assertEquals("no-store",admin.perfiles(gestor).getHeaders().getCacheControl());
        verify(service).gestionSoporte(3L);
        verify(service).perfilesAsesor(3L);
        assertEquals("no-store",admin.evidencia(gestor,1L).getHeaders().getCacheControl());
        verify(service).evidenciaGestion(3L,1L);
        verifyNoMoreInteractions(service);
    }

    @Test
    void rutasDePrepagoSeparanClienteYFinanzas() {
        verificarRutasCliente(PortalPrepagoController.class,1,false);
        verificarRutasCliente(PortalProyeccionPrepagoController.class,1,false);
        verificarRutasCliente(AtencionPrepagoController.class,2,true);
        verificarRutasCliente(FlujoPrepagoController.class,6,true);
        for(Method m:FlujoPrepagoController.class.getDeclaredMethods()){
            var permiso=m.getAnnotation(PreAuthorize.class);
            if(permiso==null||permiso.value().contains("ROLE_CLIENTE"))continue;
            assertEquals(m.getName().equals("revisar")?"hasAuthority('finance.view') and hasAuthority('finance.edit')":"hasAuthority('finance.view')",permiso.value());
        }
        for (Method m : AtencionPrepagoController.class.getDeclaredMethods()) {
            var a=m.getAnnotation(PreAuthorize.class);
            if (a==null || a.value().contains("ROLE_CLIENTE")) continue;
            if (m.getName().equals("revisar")) {
                assertEquals("hasAuthority('finance.view') and hasAuthority('finance.edit')",a.value());
            } else if (m.getName().equals("verificarHistorico")) {
                assertEquals("hasAuthority('finance.view') and hasAuthority('finance.edit') and hasAuthority('financing.configure')",a.value());
            } else if (m.getName().equals("proyectar")) {
                assertEquals("hasAuthority('finance.view') or hasAuthority('sales.view')",a.value());
            } else {
                assertEquals("hasAuthority('finance.view')",a.value());
            }
        }
    }

    private static void verificarRutasCliente(Class<?> controller,int esperadas,boolean mixto) {
        int rutas=0;
        for (Method m : controller.getDeclaredMethods()) {
            var get=m.getAnnotation(GetMapping.class);
            var post=m.getAnnotation(PostMapping.class);
            if (get==null && post==null) continue;
            String[] paths=get!=null?get.value():post.value();
            if(mixto && java.util.Arrays.stream(paths).noneMatch(p->p.startsWith("/portal-cliente/"))) continue;
            rutas++;
            assertNotNull(m.getAnnotation(PreAuthorize.class),"Ruta sin autorización: "+m.getName());
            assertEquals("hasAuthority('ROLE_CLIENTE')",m.getAnnotation(PreAuthorize.class).value());
        }
        assertEquals(esperadas,rutas);
    }

    @Test
    void rutasPrepagoRechazanActorInvalidoYUsanJwt() {
        var atenciones=mock(monolithe.core_service.service.financiamiento.AtencionPrepagoService.class);
        var proyeccion=mock(monolithe.core_service.service.financiamiento.ProyeccionFechaPrepagoService.class);
        var a=new AtencionPrepagoController(atenciones);
        var p=new PortalProyeccionPrepagoController(proyeccion);
        var payload=new JsonMapper().readTree("{\"items\":[]}");
        when(atenciones.listarCliente(9L)).thenReturn(payload);
        assertEquals("no-store",a.propias(jwt("9",List.of("ROLE_CLIENTE"))).getHeaders().getCacheControl());
        verify(atenciones).listarCliente(9L);
        assertEquals(HttpStatus.UNAUTHORIZED,assertThrows(ResponseStatusException.class,
                ()->a.propias(jwt("-1",List.of("ROLE_CLIENTE")))).getStatusCode());
        assertEquals(HttpStatus.UNAUTHORIZED,assertThrows(ResponseStatusException.class,
                ()->p.proyectar(jwt("no-numérico",List.of("ROLE_CLIENTE")),null)).getStatusCode());
        verifyNoMoreInteractions(atenciones);
        verifyNoInteractions(proyeccion);
    }

    @Test
    void todasLasConsultasUsanElSubJwtYNuncaUnParametroDeUsuario() {
        var service = mock(PortalClienteService.class);
        var storage = mock(CrmSeparacionStorageService.class);
        var documents = mock(PortalDocumentoStorageService.class);
        var c = controller(service,storage,documents);
        var mapper = new JsonMapper();
        var payload = mapper.readTree("{\"items\":[],\"total\":0}");
        when(service.documentosPrivados(9L)).thenReturn(payload);
        when(service.vouchersPrivados(9L)).thenReturn(payload);
        when(service.alertasPrivadas(9L)).thenReturn(payload);
        when(service.cronogramaPrivado(9L)).thenReturn(payload);
        when(service.lotesContratosPrivados(9L)).thenReturn(payload);
        when(service.resumenPrivado(9L)).thenReturn(payload);
        Jwt buyer = jwt("9",List.of("ROLE_CLIENTE"));

        assertEquals("no-store",c.documentos(buyer).getHeaders().getCacheControl());
        assertEquals("no-store",c.vouchers(buyer).getHeaders().getCacheControl());
        assertEquals("no-store",c.alertas(buyer).getHeaders().getCacheControl());
        assertEquals("no-store",c.cronograma(buyer).getHeaders().getCacheControl());
        assertEquals("no-store",c.lotesContratos(buyer).getHeaders().getCacheControl());
        assertEquals("no-store",c.resumen(buyer).getHeaders().getCacheControl());

        verify(service).documentosPrivados(9L);
        verify(service).vouchersPrivados(9L);
        verify(service).alertasPrivadas(9L);
        verify(service).cronogramaPrivado(9L);
        verify(service).lotesContratosPrivados(9L);
        verify(service).resumenPrivado(9L);
        verifyNoInteractions(storage,documents);
    }

    @Test
    void rechazaIdentidadesJwtInexistentesONoNumericasAntesDeConsultar() {
        var service=mock(PortalClienteService.class);
        var storage=mock(CrmSeparacionStorageService.class);
        var docs=mock(PortalDocumentoStorageService.class);
        var c=controller(service,storage,docs);
        assertEquals(HttpStatus.UNAUTHORIZED,
                assertThrows(ResponseStatusException.class,
                        ()->c.vouchers(null)).getStatusCode());
        assertEquals(HttpStatus.UNAUTHORIZED,
                assertThrows(ResponseStatusException.class,
                        ()->c.documentos(jwt("no-numerico",List.of("ROLE_CLIENTE"))))
                        .getStatusCode());
        assertEquals(HttpStatus.UNAUTHORIZED,
                assertThrows(ResponseStatusException.class,
                        ()->c.alertas(jwt("-1",List.of("ROLE_CLIENTE"))))
                        .getStatusCode());
        assertEquals(HttpStatus.UNAUTHORIZED,
                assertThrows(ResponseStatusException.class,
                        ()->c.registrarVoucher(jwt("0",List.of("ROLE_CLIENTE")),
                                null,"CUOTA")).getStatusCode());
        verifyNoInteractions(service,storage,docs);
    }

    @Test
    void vouchersPrivadosExigenAutorizacionDelActorAntesDeFirmar() {
        var service=mock(PortalClienteService.class);
        var storage=mock(CrmSeparacionStorageService.class);
        var docs=mock(PortalDocumentoStorageService.class);
        var c=controller(service,storage,docs);
        var buyer=jwt("9",List.of("ROLE_CLIENTE"));
        when(service.autorizarVoucherPrivado(9L,44L,null))
            .thenThrow(new ResponseStatusException(HttpStatus.NOT_FOUND));
        assertEquals(HttpStatus.NOT_FOUND,assertThrows(ResponseStatusException.class,
            ()->c.enlaceVoucher(buyer,44L)).getStatusCode());
        verify(service).autorizarVoucherPrivado(9L,44L,null);
        verifyNoInteractions(storage,docs);
    }

    @Test
    void documentosRevalidanActorYIdEnElServicioServidor() {
        var service=mock(PortalClienteService.class);
        var storage=mock(CrmSeparacionStorageService.class);
        var docs=mock(PortalDocumentoStorageService.class);
        var c=controller(service,storage,docs);
        var jwt=jwt("9",List.of("ROLE_CLIENTE"));
        when(docs.firmarLectura(9L,"CONTRATO",93003L))
            .thenReturn(new PortalDocumentoStorageService.EnlaceLecturaPortal(
                "https://example.invalid/firma?token=synthetic","contrato.pdf",
                "application/pdf",120));
        var response=c.enlaceDocumento(jwt,"CONTRATO",93003L);
        assertEquals(120,response.getBody().expiresInSeconds());
        assertEquals("no-store",response.getHeaders().getCacheControl());
        verify(docs).firmarLectura(9L,"CONTRATO",93003L);
        verifyNoInteractions(service,storage);
    }
}
