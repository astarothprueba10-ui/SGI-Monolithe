package monolithe.core_service.controller;
import java.math.BigDecimal;
import java.time.LocalDate;
import java.util.Map;
import monolithe.core_service.service.AsesoresFundamentosService;
import org.junit.jupiter.api.Test;
import org.springframework.security.access.prepost.PreAuthorize;
import org.springframework.security.oauth2.jwt.Jwt;
import org.springframework.web.server.ResponseStatusException;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

class AsesoresFundamentosControllerTest {
    @Test void identidadProvieneDelJwtYRespuestasPrivadas() {
        var servicio=mock(AsesoresFundamentosService.class);
        var mfa=mock(monolithe.core_service.service.CommercialMfaClient.class);
        var c=new AsesoresFundamentosController(servicio,mfa,mock(tools.jackson.databind.json.JsonMapper.class));
        var jwt=Jwt.withTokenValue("test").header("alg","none").subject("12").claims(m->m.putAll(Map.of("ignoredActor",99))).build();
        var fecha=LocalDate.of(2027,1,1);
        var r=new AsesoresFundamentosController.Tasas(null,fecha,new BigDecimal("3"),new BigDecimal("2"),"Política aprobada");
        assertEquals("no-store",c.listar(jwt).getHeaders().getCacheControl());
        doThrow(new ResponseStatusException(org.springframework.http.HttpStatus.PRECONDITION_REQUIRED)).when(mfa).exigir(jwt,0,"ASESOR_POLITICA",r,null);
        assertThrows(ResponseStatusException.class,()->c.politica(jwt,r,null));
        verify(servicio,never()).politica(anyLong(),any(),any(),any(),any());
        assertEquals("no-store",c.politica(jwt,r,"token").getHeaders().getCacheControl());
        verify(mfa).exigir(jwt,0,"ASESOR_POLITICA",r,"token");
        verify(servicio).listar(12L);
        verify(servicio).politica(12L,fecha,new BigDecimal("3"),new BigDecimal("2"),"Política aprobada");
        assertThrows(ResponseStatusException.class,()->c.listar(null));
        verifyNoMoreInteractions(servicio);
    }
    @Test void permisosSeparados() throws Exception {
        var c=AsesoresFundamentosController.class;
        assertEquals("hasAuthority('advisors.conditions_view')",c.getMethod("listar",Jwt.class).getAnnotation(PreAuthorize.class).value());
        assertEquals("hasAuthority('advisors.commercial_configure')",c.getMethod("politica",Jwt.class,AsesoresFundamentosController.Tasas.class,String.class).getAnnotation(PreAuthorize.class).value());
        assertEquals("hasAuthority('advisors.labor_configure')",c.getMethod("laboral",Jwt.class,Long.class,AsesoresFundamentosController.Laboral.class,String.class).getAnnotation(PreAuthorize.class).value());
        assertEquals("hasAuthority('advisors.commercial_configure')",c.getMethod("externo",Jwt.class,AsesoresFundamentosController.AltaExterna.class,String.class).getAnnotation(PreAuthorize.class).value());
        assertEquals("hasAuthority('advisors.commercial_configure')",c.getMethod("tasasExternas",Jwt.class,Long.class,AsesoresFundamentosController.Tasas.class,String.class).getAnnotation(PreAuthorize.class).value());
    }
}
