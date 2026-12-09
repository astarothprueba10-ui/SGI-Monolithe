package monolithe.core_service.service;
import org.junit.jupiter.api.Test;
import static org.junit.jupiter.api.Assertions.*;
class AsesoresMarcacionesMensajesTest {
    @Test void distingueErrorDeTerminalesDeCondicionesEconomicas(){
        String texto=AsesoresFundamentosService.errorAsistencia("SELECT public.sp_asesores_terminales_listar_v1(?)","SQLSTATE 42883: detalle interno");
        assertTrue(texto.contains("consultar los terminales autorizados"));
        assertFalse(texto.contains("detalle interno"));
        assertNull(AsesoresFundamentosService.errorAsistencia("SELECT public.sp_asesores_politica_version_v1(?)","error"));
    }
    @Test void conservaMensajesSegurosDeNegocio(){
        assertEquals("Sede no autorizada para el asesor.",AsesoresFundamentosService.errorAsistencia("sp_asesores_marcar_v1","ERROR: ASESOR_DENEGADO|Sede no autorizada para el asesor."));
        assertEquals("GPS no disponible o precisión insuficiente.",AsesoresFundamentosService.errorAsistencia("sp_asesores_marcar_v1","ERROR: ASESOR_INVALIDO|GPS no disponible o precisión insuficiente."));
        assertEquals("Terminal no autorizado o revocado.",AsesoresFundamentosService.errorAsistencia("sp_asesores_qr_terminal_v1","ERROR: ASESOR_DENEGADO|Terminal no autorizado o revocado."));
    }
}
