package com.fraudengine.learning;

/** Jackson serializes these record components as JSON properties. */
public record LessonResponse(int lesson, String topic, String message) {
}
