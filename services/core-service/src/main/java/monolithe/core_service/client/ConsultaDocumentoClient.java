package monolithe.core_service.client;

import monolithe.core_service.dto.DatosPersonaCrm;
import java.util.Optional;

/** Consulta externa de documentos sin crear ni modificar personas. */
public interface ConsultaDocumentoClient {
    /** Obtiene los nombres vinculados al DNI solicitado. */
    Optional<DatosPersonaCrm> consultarDni(String numero);

    /** Obtiene la razón social vinculada al RUC solicitado. */
    Optional<String> consultarRazonSocial(String numero);
}
