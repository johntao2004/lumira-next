package com.lumira.platform.common;

import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.content;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

import com.lumira.plugins.dictionaries.DictionaryController;
import com.lumira.plugins.dictionaries.DictionaryService;
import org.junit.jupiter.api.Test;
import org.slf4j.MDC;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;
import org.springframework.test.web.servlet.setup.MockMvcBuilders;

class ApiRequestProblemDetailsTest {
    private final DictionaryService service = mock(DictionaryService.class);
    private final MockMvc mvc =
            MockMvcBuilders.standaloneSetup(new DictionaryController(service))
                    .setControllerAdvice(new ApiExceptionHandler())
                    .build();

    @Test
    void missingRequiredVersionUsesBadRequestProblemDetails() throws Exception {
        MDC.put(RequestCorrelationFilter.MDC_KEY, "req-test-12345678");
        try {
            mvc.perform(delete("/api/platform/dictionaries/00000000-0000-0000-0000-000000000001"))
                    .andExpect(status().isBadRequest())
                    .andExpect(
                            content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                    .andExpect(jsonPath("$.status").value(400))
                    .andExpect(jsonPath("$.detail").value("invalidRequest"))
                    .andExpect(
                            jsonPath("$.type")
                                    .value("https://errors.lumira.local/problems/invalid-request"))
                    .andExpect(jsonPath("$.code").value("A0400"))
                    .andExpect(jsonPath("$.traceId").value("req-test-12345678"));
            verifyNoInteractions(service);
        } finally {
            MDC.remove(RequestCorrelationFilter.MDC_KEY);
        }
    }

    @Test
    void unsupportedRequestMediaUsesUnsupportedMediaProblemDetails() throws Exception {
        mvc.perform(
                        post("/api/platform/dictionaries")
                                .contentType(MediaType.TEXT_PLAIN)
                                .content("{\"code\":\"example\"}"))
                .andExpect(status().isUnsupportedMediaType())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.status").value(415))
                .andExpect(jsonPath("$.detail").value("invalidRequest"))
                .andExpect(
                        jsonPath("$.type")
                                .value(
                                        "https://errors.lumira.local/problems/unsupported-media-type"))
                .andExpect(jsonPath("$.code").value("A0415"));
        verifyNoInteractions(service);
    }

    @Test
    void malformedBodyAndParameterKeepProblemDetailsContract() throws Exception {
        mvc.perform(
                        post("/api/platform/dictionaries")
                                .contentType(MediaType.APPLICATION_JSON)
                                .content("{"))
                .andExpect(status().isBadRequest())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.detail").value("invalidRequest"))
                .andExpect(
                        jsonPath("$.type")
                                .value("https://errors.lumira.local/problems/invalid-request"))
                .andExpect(jsonPath("$.code").value("A0400"));
        mvc.perform(
                        delete("/api/platform/dictionaries/00000000-0000-0000-0000-000000000001")
                                .param("version", "invalid"))
                .andExpect(status().isBadRequest())
                .andExpect(content().contentTypeCompatibleWith(MediaType.APPLICATION_PROBLEM_JSON))
                .andExpect(jsonPath("$.detail").value("invalidRequest"))
                .andExpect(jsonPath("$.code").value("A0400"));
        verifyNoInteractions(service);
    }
}
