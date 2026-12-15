import { useContext } from 'react'
import { BackendConnectionContext } from '../context/BackendConnectionContext'

export function useBackendConnection() {
  const ctx = useContext(BackendConnectionContext)
  if (!ctx) {
    throw new Error('useBackendConnection must be used within BackendConnectionProvider')
  }
  return ctx
}
