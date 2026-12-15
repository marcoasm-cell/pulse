// Logged-in session, persisted in localStorage so a reload keeps you signed in.

import { goto } from '$app/navigation';
import { api, configure, type AuthResponse, type User } from './api';

const KEY = 'pulse.session';

function load(): AuthResponse | null {
	try {
		return JSON.parse(localStorage.getItem(KEY) ?? 'null');
	} catch {
		return null;
	}
}

let current = $state<AuthResponse | null>(load());

export const session = {
	get user(): User | null {
		return current?.user ?? null;
	},
	get token(): string | null {
		return current?.token ?? null;
	},
	set(auth: AuthResponse) {
		current = auth;
		localStorage.setItem(KEY, JSON.stringify(auth));
		configure({ token: auth.token });
	},
	// Refreshes the stored profile, e.g. after the admin flag changed.
	setUser(user: User) {
		if (current) this.set({ ...current, user });
	},
	// Works in another of the user's organizations: a token for it, then the
	// app reloads from the dashboard, since everything shown was the other's.
	async switchOrganization(id: number) {
		this.set(await api.switchOrganization(id));
		location.assign('/');
	},
	clear() {
		current = null;
		localStorage.removeItem(KEY);
		configure({ token: null });
		goto('/login');
	}
};

configure({ token: session.token, onUnauthorized: () => session.clear() });
