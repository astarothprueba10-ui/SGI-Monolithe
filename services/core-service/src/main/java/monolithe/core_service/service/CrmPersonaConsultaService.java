package monolithe.core_service.service;

import lombok.RequiredArgsConstructor;
import monolithe.core_service.client.ConsultaDocumentoClient;
import monolithe.core_service.dto.ConsultaPersonaCrmRequest;
import monolithe.core_service.dto.ConsultaPersonaCrmResponse;
import monolithe.core_service.exception.ConsultaIdentidadNoDisponibleException;
import monolithe.core_service.repository.CrmPersonaConsultaRepository;
import org.springframework.stereotype.Service;

/** Resuelve nombres locales y consulta DNI o RUC en el proveedor cuando falta un registro. */
@Service
@RequiredArgsConstructor
public class CrmPersonaConsultaService {
    private final CrmPersonaConsultaRepository repository;
    private final ConsultaDocumentoClient documentos;

    /** Valida el documento y conserva el registro manual si no se obtiene información. */
    public ConsultaPersonaCrmResponse consultar(ConsultaPersonaCrmRequest documento) {
        DocumentoConsultaCrm.validar(documento.tipoDocumento(), documento.numeroDocumento());
        var local = repository.buscar(documento.tipoDocumento(), documento.numeroDocumento());
        if (local.isPresent()) return ConsultaPersonaCrmResponse.encontrada(documento, local.get(), "MONOLITHE");
        try {
            return switch (documento.tipoDocumento()) {
                case "DNI" -> consultarDni(documento);
                case "RUC" -> consultarRuc(documento);
                default -> noEncontrada(documento);
            };
        } catch (ConsultaIdentidadNoDisponibleException ex) {
            return ConsultaPersonaCrmResponse.sinDatos(documento, "NO_DISPONIBLE",
                    "La consulta de identidad no está disponible. Puedes completar los datos manualmente.");
        }
    }

    private ConsultaPersonaCrmResponse consultarDni(ConsultaPersonaCrmRequest documento) {
        return documentos.consultarDni(documento.numeroDocumento())
                .map(persona -> ConsultaPersonaCrmResponse.encontrada(documento, persona, "DNI"))
                .orElseGet(() -> noEncontrada(documento));
    }

    private ConsultaPersonaCrmResponse consultarRuc(ConsultaPersonaCrmRequest documento) {
        if (!DocumentoConsultaCrm.rucConsultable(documento.numeroDocumento())) {
            return ConsultaPersonaCrmResponse.sinDatos(documento, "RUC_INVALIDO",
                    "Revisa los 11 dígitos del RUC, incluido el dígito verificador.");
        }
        return documentos.consultarRazonSocial(documento.numeroDocumento())
                .map(razonSocial -> responderRucConfirmado(documento, razonSocial))
                .orElseGet(() -> noEncontrada(documento));
    }

    private ConsultaPersonaCrmResponse responderRucConfirmado(ConsultaPersonaCrmRequest documento, String razonSocial) {
        var respuestaRuc = ConsultaPersonaCrmResponse.rucEncontrado(documento, razonSocial);
        String ruc = documento.numeroDocumento();
        if (!ruc.startsWith("10")) return respuestaRuc;

        String dni = ruc.substring(2, 10);
        try {
            return repository.buscar("DNI", dni)
                    .or(() -> documentos.consultarDni(dni))
                    .map(persona -> ConsultaPersonaCrmResponse.encontrada(documento, persona, "RUC"))
                    .orElse(respuestaRuc);
        } catch (ConsultaIdentidadNoDisponibleException ex) {
            return respuestaRuc;
        }
    }

    private ConsultaPersonaCrmResponse noEncontrada(ConsultaPersonaCrmRequest documento) {
        return ConsultaPersonaCrmResponse.sinDatos(documento, "NO_ENCONTRADO",
                "No encontramos datos para este documento. Completa los datos de la persona manualmente.");
    }
}
