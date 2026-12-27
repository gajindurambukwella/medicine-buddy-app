"use strict";

const menuButton = document.querySelector(".menu-toggle");
const navigation = document.querySelector("#site-nav");

// Reveal content as it enters the viewport. Unsupported browsers and people
// who prefer reduced motion get the complete page without motion effects.
const reduceMotion = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
if ("IntersectionObserver" in window && !reduceMotion) {
  const revealTargets = document.querySelectorAll(
    ".intro, .section-heading, .feature-card, .how-heading, .step-card, .scan-copy, .scan-photo, .safety-intro, .safety-item, .privacy-strip, .download-copy, .download-side, .contact-copy, .contact-card"
  );

  revealTargets.forEach((element, index) => {
    element.classList.add("motion-reveal");
    element.style.setProperty("--reveal-delay", `${(index % 3) * 75}ms`);
  });

  document.documentElement.classList.add("motion-ready");
  const revealObserver = new IntersectionObserver((entries, observer) => {
    entries.forEach((entry) => {
      if (entry.isIntersecting) {
        entry.target.classList.add("is-visible");
        observer.unobserve(entry.target);
      }
    });
  }, { rootMargin: "0px 0px -44px 0px", threshold: 0.12 });

  revealTargets.forEach((element) => revealObserver.observe(element));
}

if (menuButton && navigation) {
  menuButton.addEventListener("click", () => {
    const isOpen = menuButton.getAttribute("aria-expanded") === "true";
    menuButton.setAttribute("aria-expanded", String(!isOpen));
    menuButton.setAttribute("aria-label", isOpen ? "Open navigation" : "Close navigation");
    navigation.classList.toggle("is-open", !isOpen);
  });

  document.addEventListener("keydown", (event) => {
    if (event.key === "Escape" && menuButton.getAttribute("aria-expanded") === "true") {
      menuButton.setAttribute("aria-expanded", "false");
      menuButton.setAttribute("aria-label", "Open navigation");
      navigation.classList.remove("is-open");
      menuButton.focus();
    }
  });

  navigation.querySelectorAll("a").forEach((link) => {
    link.addEventListener("click", () => {
      menuButton.setAttribute("aria-expanded", "false");
      menuButton.setAttribute("aria-label", "Open navigation");
      navigation.classList.remove("is-open");
    });
  });
}

const year = document.querySelector("#year");
if (year) year.textContent = String(new Date().getFullYear());

const contactForm = document.querySelector("#contact-form");
if (contactForm) {
  contactForm.addEventListener("submit", (event) => {
    event.preventDefault();
    if (!contactForm.reportValidity()) return;

    const formData = new FormData(contactForm);
    const recipient = contactForm.dataset.recipient;
    const subject = encodeURIComponent("Medicine Buddy website message");
    const body = encodeURIComponent(
      "Name: " + String(formData.get("name") || "").trim() + "\n" +
      "Reply to: " + String(formData.get("email") || "").trim() + "\n\n" +
      String(formData.get("message") || "").trim()
    );
    const status = document.querySelector("#form-status");
    if (status) status.textContent = "Your email app should open with the message ready. Please review it and choose whether to send.";
    window.location.href = "mailto:" + recipient + "?subject=" + subject + "&body=" + body;
  });
}
