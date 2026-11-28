package monolithe.core_service.service;

import monolithe.core_service.client.ConsultaDocumentoClient;
import monolithe.core_service.dto.ConsultaPersonaCrmRequest;
import monolithe.core_service.dto.DatosPersonaCrm;
import monolithe.core_service.exception.ConsultaIdentidadNoDisponibleException;
import monolithe.core_service.exception.ReglaNegocioException;
import monolithe.core_service.repository.CrmPersonaConsultaRepository;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.params.ParameterizedTest;
import org.junit.jupiter.params.provider.CsvSource;
import java.util.Optional;
import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.Mockito.*;

class CrmPersonaConsultaServiceTest {
    private CrmPersonaConsultaRepository repository;
    private ConsultaDocumentoClient provider;
    private CrmPersonaConsultaService service;
    private final DatosPersonaCrm persona = new DatosPersonaCrm("Lucía", "Prueba", "Ejemplo");

    @BeforeEach
    void preparar() {
        repository = mock(CrmPersonaConsultaRepository.class);
        provider = mock(ConsultaDocumentoClient.class);
        service = new CrmPersonaConsultaService(repository, provider);
    }

    @ParameterizedTest
    @CsvSource({"DNI,00000001", "RUC,10000000001", "CE,000000001", "PASAPORTE,A00001"})
    void priorizaLaPersonaLocalSinConsumirElProveedor(String tipo, String numero) {
        when(repository.buscar(tipo, numero)).thenReturn(Optional.of(persona));
        var response = service.consultar(new ConsultaPersonaCrmRequest(tipo, numero));
        assertEquals("ENCONTRADO", response.estado());
        assertEquals("MONOLITHE", response.fuente());
        assertEquals(persona, response.persona());
        verifyNoInteractions(provider);
    }

    @Test
    void consultaElDniNuevoEnElProveedor() {
        when(repository.buscar("DNI", "00000001")).thenReturn(Optional.empty());
        when(provider.consultarDni("00000001")).thenReturn(Optional.of(persona));
        var response = service.consultar(new ConsultaPersonaCrmRequest("DNI", "00000001"));
        assertEquals("DNI", response.fuente());
        assertEquals("00000001", response.numeroDocumento());
        assertEquals(persona, response.persona());
    }

    @Test
    void noInventaPersonasNiHaceConsultasExternasParaOtrosDocumentos() {
        when(repository.buscar("CE", "000000001")).thenReturn(Optional.empty());
        var response = service.consultar(new ConsultaPersonaCrmRequest("CE", "000000001"));
        assertEquals("NO_ENCONTRADO", response.estado());
        assertNull(response.persona());
        verifyNoInteractions(provider);
    }

    @Test
    void permiteRegistroManualCuandoElProveedorNoEstaDisponible() {
        when(repository.buscar("DNI", "00000001")).thenReturn(Optional.empty());
        when(provider.consultarDni("00000001")).thenThrow(new ConsultaIdentidadNoDisponibleException());
        var response = service.consultar(new ConsultaPersonaCrmRequest("DNI", "00000001"));
        assertEquals("NO_DISPONIBLE", response.estado());
        assertNull(response.persona());
    }

    @Test
    void distingueElDniNoEncontradoDeUnaFallaDelProveedor() {
        when(repository.buscar("DNI", "00000001")).thenReturn(Optional.empty());
        when(provider.consultarDni("00000001")).thenReturn(Optional.empty());
        assertEquals("NO_ENCONTRADO", service.consultar(new ConsultaPersonaCrmRequest("DNI", "00000001")).estado());
    }

    @ParameterizedTest
    @CsvSource({"20000000001", "20000000010", "20000000061"})
    void muestraLaRazonSocialExternaSeparadaDeLosNombres(String numero) {
        when(provider.consultarRazonSocial(numero)).thenReturn(Optional.of("EMPRESA DE PRUEBA S.A.C."));
        var response = service.consultar(new ConsultaPersonaCrmRequest("RUC", numero));
        assertEquals("ENCONTRADO", response.estado());
        assertEquals("RUC", response.fuente());
        assertEquals("EMPRESA DE PRUEBA S.A.C.", response.razonSocial());
        assertNull(response.persona());
        verify(provider, never()).consultarDni(anyString());
    }

    @Test
    void recuperaLosNombresSeparadosDelTitularDeUnRuc10Confirmado() {
        String ruc = "10000000014";
        var titular = new DatosPersonaCrm("LUCÍA MARÍA", "DE LA CRUZ", "DEL RÍO");
        when(provider.consultarRazonSocial(ruc)).thenReturn(Optional.of("DE LA CRUZ DEL RÍO LUCÍA MARÍA"));
        when(provider.consultarDni("00000001")).thenReturn(Optional.of(titular));
        var response = service.consultar(new ConsultaPersonaCrmRequest("RUC", ruc));
        assertEquals("ENCONTRADO", response.estado());
        assertEquals("RUC", response.tipoDocumento());
        assertEquals("RUC", response.fuente());
        assertEquals(ruc, response.numeroDocumento());
        assertEquals(titular, response.persona());
        assertNull(response.razonSocial());
        var llamadas = inOrder(provider);
        llamadas.verify(provider).consultarRazonSocial(ruc);
        llamadas.verify(provider).consultarDni("00000001");
    }

    @Test
    void recuperaElTitularDelDniRegistradoEnMonolithe() {
        String ruc = "10000000014";
        when(provider.consultarRazonSocial(ruc)).thenReturn(Optional.of("PRUEBA EJEMPLO LUCÍA"));
        when(repository.buscar("DNI", "00000001")).thenReturn(Optional.of(persona));
        var response = service.consultar(new ConsultaPersonaCrmRequest("RUC", ruc));
        assertEquals(persona, response.persona());
        verify(provider, never()).consultarDni(anyString());
    }

    @Test
    void unRuc10SinRegistroNoConsultaElDniContenido() {
        String ruc = "10000000014";
        when(provider.consultarRazonSocial(ruc)).thenReturn(Optional.empty());
        var response = service.consultar(new ConsultaPersonaCrmRequest("RUC", ruc));
        assertEquals("NO_ENCONTRADO", response.estado());
        verify(repository, never()).buscar(eq("DNI"), anyString());
        verify(provider, never()).consultarDni(anyString());
    }

    @Test
    void muestraElNombreRegistradoCuandoElDniDelRuc10NoTieneCoincidencia() {
        String ruc = "10000000014";
        when(provider.consultarRazonSocial(ruc)).thenReturn(Optional.of("PRUEBA EJEMPLO LUCÍA"));
        when(provider.consultarDni("00000001")).thenReturn(Optional.empty());
        var response = service.consultar(new ConsultaPersonaCrmRequest("RUC", ruc));
        assertEquals("ENCONTRADO", response.estado());
        assertEquals("PRUEBA EJEMPLO LUCÍA", response.razonSocial());
        assertNull(response.persona());
    }

    @Test
    void conservaElResultadoRuc10CuandoFallaLaConsultaComplementariaDni() {
        String ruc = "10000000014";
        when(provider.consultarRazonSocial(ruc)).thenReturn(Optional.of("PRUEBA EJEMPLO LUCÍA"));
        when(provider.consultarDni("00000001")).thenThrow(new ConsultaIdentidadNoDisponibleException());
        var response = service.consultar(new ConsultaPersonaCrmRequest("RUC", ruc));
        assertEquals("ENCONTRADO", response.estado());
        assertEquals("PRUEBA EJEMPLO LUCÍA", response.razonSocial());
        assertNull(response.persona());
    }

    @ParameterizedTest
    @CsvSource({"20000000002", "10000000015"})
    void informaUnRucInvalidoSinConsumirElProveedor(String numero) {
        var response = service.consultar(new ConsultaPersonaCrmRequest("RUC", numero));
        assertEquals("RUC_INVALIDO", response.estado());
        assertNull(response.razonSocial());
        verifyNoInteractions(provider);
    }

    @Test
    void permiteRegistrarManualmenteUnRucSinResultadoExterno() {
        var documento = new ConsultaPersonaCrmRequest("RUC", "20000000001");
        when(provider.consultarRazonSocial(documento.numeroDocumento())).thenReturn(Optional.empty());
        assertEquals("NO_ENCONTRADO", service.consultar(documento).estado());
        when(provider.consultarRazonSocial(documento.numeroDocumento()))
                .thenThrow(new ConsultaIdentidadNoDisponibleException());
        assertEquals("NO_DISPONIBLE", service.consultar(documento).estado());
    }

    @ParameterizedTest
    @CsvSource({"DNI,123", "DNI,ABCDEFGH", "RUC,12345678", "CE,12345678", "PASAPORTE,A1234", "OTRO,12345678"})
    void rechazaDocumentosInvalidosSinConsultarFuentes(String tipo, String numero) {
        assertThrows(ReglaNegocioException.class, () -> service.consultar(new ConsultaPersonaCrmRequest(tipo, numero)));
        verifyNoInteractions(repository, provider);
    }
}
